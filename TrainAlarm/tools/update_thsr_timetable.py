#!/usr/bin/env python3
"""Downloads THSR's official timetable from www.thsrc.com.tw and saves it inside the app.

No TDX key is needed. The app uses this built-in copy when it has no TDX key
(for example on friends' iPhones).

THSR changes its timetable a few times a year. To refresh the copy, run this on
your Mac from the repository folder, then rebuild the app in Xcode:

    python3 TrainAlarm/tools/update_thsr_timetable.py

By default it reads the week starting next Monday. Avoid weeks with public
holidays, which have extra trains. To choose the week yourself:

    python3 TrainAlarm/tools/update_thsr_timetable.py --week-start 2027-03-01

It makes a few hundred small requests, spaced out, and takes several minutes.
"""
import argparse
import datetime
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

SITE = "https://www.thsrc.com.tw"
OUTPUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "TrainAlarm", "THSRTimetable.json")
DELAY = 0.4  # seconds between requests, to be polite to THSR's server

# North to south. (website code, TDX station ID, Chinese name, English name, station page)
STATIONS = [
    ("NanGang", "0990", "南港", "Nangang", "2f940836-cedc-41ef-8e28-c2336ac8fe68"),
    ("TaiPei", "1000", "台北", "Taipei", "977abb69-413a-4ccf-a109-0272c24fd490"),
    ("BanQiao", "1010", "板橋", "Banqiao", "e6e26e66-7dc1-458f-b2f3-71ce65fdc95f"),
    ("TaoYuan", "1020", "桃園", "Taoyuan", "fbd828d8-b1da-4b06-a3bd-680cdca4d2cd"),
    ("XinZhu", "1030", "新竹", "Hsinchu", "a7a04c89-900b-4798-95a3-c01c455622f4"),
    ("MiaoLi", "1035", "苗栗", "Miaoli", "e8fc2123-2aaf-46ff-ad79-51d4002a1ef3"),
    ("TaiZhong", "1040", "台中", "Taichung", "3301e395-46b8-47aa-aa37-139e15708779"),
    ("ZhangHua", "1043", "彰化", "Changhua", "38b8c40b-aef0-4d66-b257-da96ec51620e"),
    ("YunLin", "1047", "雲林", "Yunlin", "5f4c7bb0-c676-4e39-8d3c-f12fc188ee5f"),
    ("JiaYi", "1050", "嘉義", "Chiayi", "60831846-f0e4-47f6-9b5b-46323ebdcef7"),
    ("TaiNan", "1060", "台南", "Tainan", "9c5ac6ca-ec89-48f8-aab0-41b738cb1814"),
    ("ZuoYing", "1070", "左營", "Zuoying", "f2519629-5973-4d08-913b-479cce78a356"),
]
INDEX_BY_NAME = {zh: i for i, (_, _, zh, _, _) in enumerate(STATIONS)}
HEADERS = {"User-Agent": "Mozilla/5.0 (TrainAlarm timetable updater)"}


def request(url, form=None, attempts=4):
    data = urllib.parse.urlencode(form).encode() if form else None
    for attempt in range(attempts):
        try:
            time.sleep(DELAY)
            with urllib.request.urlopen(urllib.request.Request(url, data=data, headers=HEADERS), timeout=60) as response:
                return response.read().decode("utf-8")
        except Exception as error:  # network hiccup: wait and retry
            if attempt == attempts - 1:
                raise
            print(f"  retrying after error: {error}")
            time.sleep(2 * (attempt + 1))


def station_coordinates():
    result = {}
    for code, _, zh, _, page in STATIONS:
        html = request(f"{SITE}/ArticleContent/{page}")
        match = re.search(r"query=(2[1-6]\.\d+),(12[0-2]\.\d+)", html)
        if not match:
            sys.exit(f"Couldn't find the location of {zh} station on THSR's website. Nothing was saved.")
        result[code] = (float(match.group(1)), float(match.group(2)))
    return result


def search(origin, destination, day):
    """All trains from station index `origin` to `destination` on `day`."""
    date = day.strftime("%Y/%m/%d")
    text = request(f"{SITE}/TimeTable/Search", {
        "SearchType": "S", "Lang": "TW",
        "StartStation": STATIONS[origin][0], "EndStation": STATIONS[destination][0],
        "OutWardSearchDate": date, "OutWardSearchTime": "00:00",
        "ReturnSearchDate": date, "ReturnSearchTime": "00:00",
        "DiscountType": "",
    })
    result = json.loads(text)
    if not result.get("success"):
        raise RuntimeError(f"THSR search failed for {STATIONS[origin][2]} → {STATIONS[destination][2]} on {date}")
    return result["data"]["DepartureTable"]["TrainItem"] or []


class Day:
    """Everything learned about one day's trains."""

    def __init__(self):
        self.departures = {}  # train number -> {station index: "HH:mm"} (stops only)
        self.arrivals = {}    # train number -> {station index: "HH:mm"}
        self.southbound = {}  # train number -> True if it runs north to south

    def add(self, items, origin, destination):
        for item in items:
            number = item["TrainNumber"]
            stops = {}
            for info in item.get("StationInfo") or []:
                index = INDEX_BY_NAME.get(info.get("StationName"))
                if index is not None and info.get("Show") and info.get("DepartureTime"):
                    stops[index] = info["DepartureTime"][:5]
            self.departures.setdefault(number, {}).update(stops)
            self.southbound[number] = origin < destination
            if item.get("DestinationTime"):
                self.arrivals.setdefault(number, {})[destination] = item["DestinationTime"][:5]

    def ordered_stops(self, number):
        """Station indexes in the order the train visits them."""
        return sorted(self.departures[number], reverse=not self.southbound[number])


def scan_day(day, known_routes, arrival_cache):
    """Find every train running on `day` and its stop times."""
    record = Day()
    n = len(STATIONS)
    pairs = set()
    if known_routes is None:
        # First day: every ordered pair of stations, so no train can be missed.
        pairs = {(i, j) for i in range(n) for j in range(n) if i != j}
    else:
        # Later days: each known start/end combination, plus every station to/from both ends.
        pairs |= known_routes
        for i in range(n):
            pairs |= {(i, n - 1), (0, i), (i, 0), (n - 1, i)}
        pairs = {(i, j) for i, j in pairs if i != j}
    for origin, destination in sorted(pairs):
        record.add(search(origin, destination, day), origin, destination)

    # Fill in arrival times we haven't seen yet (the time a train reaches a stop
    # is only shown when that stop is the search destination).
    # Reuse ones learned on earlier days when the train's times are the same.
    def segments():
        for number in record.departures:
            keys = record.ordered_stops(number)
            times = record.departures[number]
            for previous, stop in zip(keys, keys[1:]):
                yield number, previous, stop, (number, previous, times[previous], stop, times[stop])

    missing = set()
    for number, previous, stop, cache_key in segments():
        arrivals = record.arrivals.setdefault(number, {})
        if stop not in arrivals:
            if cache_key in arrival_cache:
                arrivals[stop] = arrival_cache[cache_key]
            else:
                missing.add((previous, stop))
    for origin, destination in sorted(missing):
        record.add(search(origin, destination, day), origin, destination)
    for number, _, stop, cache_key in segments():
        if stop in record.arrivals.get(number, {}):
            arrival_cache[cache_key] = record.arrivals[number][stop]
    return record


def build(week_start):
    coordinates = station_coordinates()
    print("Got station locations.")

    patterns = {}  # (train number, stops) -> set of weekday indexes (0 = Monday)
    known_routes = None
    arrival_cache = {}
    for offset in range(7):
        day = week_start + datetime.timedelta(days=offset)
        print(f"Reading {day:%Y-%m-%d (%a)}…")
        record = scan_day(day, known_routes, arrival_cache)
        routes = set()
        for number in record.departures:
            keys = record.ordered_stops(number)
            if len(keys) < 2:
                continue
            routes.add((keys[0], keys[-1]))
            stops = []
            for position, key in enumerate(keys):
                stop = {"s": STATIONS[key][1]}
                arrival = record.arrivals.get(number, {}).get(key)
                departure = record.departures[number][key]
                if position == len(keys) - 1:
                    stop["a"] = arrival or departure
                else:
                    if position > 0 and arrival:
                        stop["a"] = arrival
                    stop["d"] = departure
                stops.append(stop)
            key = (number, json.dumps(stops, sort_keys=True))
            patterns.setdefault(key, set()).add(offset)
        known_routes = routes if known_routes is None else known_routes | routes
        print(f"  {len(record.departures)} trains")

    trains = []
    for (number, stops_json), weekdays in patterns.items():
        trains.append({
            "no": number,
            "days": "".join("1" if i in weekdays else "0" for i in range(7)),
            "stops": json.loads(stops_json),
        })
    trains.sort(key=lambda t: (t["stops"][0].get("d", ""), t["no"]))

    return {
        "source": "Taiwan High Speed Rail official timetable (www.thsrc.com.tw)",
        "downloaded": datetime.date.today().isoformat(),
        "sampleWeek": week_start.isoformat(),
        "stations": [
            {"id": tdx_id, "nameZh": zh, "nameEn": en,
             "lat": coordinates[code][0], "lon": coordinates[code][1]}
            for code, tdx_id, zh, en, _ in STATIONS
        ],
        "trains": trains,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--week-start", help="a Monday, YYYY-MM-DD (default: next Monday)")
    parser.add_argument("--output", default=OUTPUT)
    args = parser.parse_args()

    if args.week_start:
        week_start = datetime.date.fromisoformat(args.week_start)
    else:
        today = datetime.date.today()
        week_start = today + datetime.timedelta(days=7 - today.weekday())
    if week_start.weekday() != 0:
        sys.exit("--week-start must be a Monday.")

    data = build(week_start)
    if len(data["trains"]) < 100:
        sys.exit(f"Only found {len(data['trains'])} trains, which looks wrong. Nothing was saved.")
    with open(args.output, "w", encoding="utf-8") as fh:
        json.dump(data, fh, ensure_ascii=False, separators=(",", ":"))
        fh.write("\n")
    print(f"Saved {len(data['trains'])} train schedules to {os.path.normpath(args.output)}")


if __name__ == "__main__":
    main()

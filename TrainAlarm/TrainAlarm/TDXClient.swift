import Foundation

/// Talks to TDX (Taiwan's official open transport data service, tdx.transportdata.tw).
///
/// Note: for THSR, TDX publishes stations, timetables and service alerts, but
/// no live per-train delay data. GPS provides the "live" part of this app.
actor TDXClient {
    static let shared = TDXClient()

    private let tokenURL = URL(string: "https://tdx.transportdata.tw/auth/realms/TDXConnect/protocol/openid-connect/token")!
    private let baseURL = URL(string: "https://tdx.transportdata.tw/api/basic/v2/Rail/THSR/")!

    private var cachedToken: String?
    private var tokenExpiry = Date.distantPast

    // MARK: - Public API

    /// All THSR stations, north to south.
    func stations() async throws -> [Station] {
        let rows: [StationDTO] = try await get("Station")
        return rows.map { row in
            Station(
                id: row.stationID,
                nameZh: row.name?.zh ?? row.stationID,
                nameEn: row.name?.en ?? "",
                latitude: row.position?.lat,
                longitude: row.position?.lon
            )
        }
    }

    /// Trains running between two stations on a given day (Taiwan date).
    func trains(from originID: String, to destinationID: String, on date: Date) async throws -> [TrainOption] {
        let day = Self.dayFormatter.string(from: date)
        let rows: [ODTrainDTO] = try await get("DailyTimetable/OD/\(originID)/to/\(destinationID)/\(day)")
        return rows.compactMap { row in
            let trainDay = row.trainDate ?? day
            guard let departure = Self.makeDate(day: trainDay, time: row.origin.departureTime ?? row.origin.arrivalTime),
                  var arrival = Self.makeDate(day: trainDay, time: row.destination.arrivalTime ?? row.destination.departureTime)
            else { return nil }
            if arrival < departure { arrival.addTimeInterval(24 * 60 * 60) } // runs past midnight
            return TrainOption(
                trainNo: row.info.trainNo,
                departure: departure,
                arrival: arrival,
                endingStationName: row.info.endingStationName?.zh ?? ""
            )
        }
    }

    /// Current THSR service alerts (delays, suspensions). Empty when service is normal.
    func serviceAlerts() async -> [String] {
        guard let rows: [AlertDTO] = try? await get("AlertInfo") else { return [] }
        return rows.compactMap { alert in
            guard let title = alert.title, !title.isEmpty else { return nil }
            if title.contains("正常") || title.lowercased().contains("normal") { return nil }
            if let description = alert.description, !description.isEmpty {
                return "\(title): \(description)"
            }
            return title
        }
    }

    /// Forget the cached login token (call after changing the key).
    func resetToken() {
        cachedToken = nil
        tokenExpiry = .distantPast
    }

    // MARK: - Networking

    private func accessToken() async throws -> String {
        if let cachedToken, Date() < tokenExpiry { return cachedToken }

        let clientID = Keychain.get(Keys.clientID)
        let clientSecret = Keychain.get(Keys.clientSecret)
        guard !clientID.isEmpty, !clientSecret.isEmpty else { throw TDXError.missingCredentials }

        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncode([
            "grant_type": "client_credentials",
            "client_id": clientID,
            "client_secret": clientSecret,
        ]).data(using: .utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw status == 400 || status == 401 ? TDXError.badCredentials : TDXError.http(status)
        }
        let token = try JSONDecoder().decode(TokenResponse.self, from: data)
        cachedToken = token.accessToken
        // Refresh a little early to be safe.
        tokenExpiry = Date().addingTimeInterval(max(60, (token.expiresIn ?? 3600) - 300))
        return token.accessToken
    }

    private func get<T: Decodable>(_ path: String, retryOnAuthFailure: Bool = true) async throws -> T {
        let token = try await accessToken()

        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "$format", value: "JSON")]
        guard let url = components?.url else { throw TDXError.http(0) }

        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0

        if status == 401 && retryOnAuthFailure {
            resetToken()
            return try await get(path, retryOnAuthFailure: false)
        }
        guard (200..<300).contains(status) else {
            throw status == 429 ? TDXError.rateLimited : TDXError.http(status)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Helpers

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TaipeiTime.zone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TaipeiTime.zone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    private static func makeDate(day: String, time: String?) -> Date? {
        guard let time else { return nil }
        // TDX gives "HH:mm"; drop seconds if they ever appear ("HH:mm:ss").
        let hhmm = String(time.prefix(5))
        return dateTimeFormatter.date(from: "\(day) \(hhmm)")
    }

    private static func formEncode(_ fields: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return fields.map { key, value in
            let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(key)=\(encoded)"
        }.joined(separator: "&")
    }
}

enum TDXError: LocalizedError {
    case missingCredentials
    case badCredentials
    case rateLimited
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .missingCredentials:
            return "Add your free TDX Client ID and Client Secret in Settings (gear icon, top right)."
        case .badCredentials:
            return "TDX didn't accept your Client ID / Secret. Check them in Settings."
        case .rateLimited:
            return "TDX says too many requests. Wait a minute and try again."
        case .http(let code):
            return "TDX request failed (error \(code)). Check your internet connection and try again."
        }
    }
}

// MARK: - TDX JSON shapes (only the fields we use)

private struct TokenResponse: Decodable {
    let accessToken: String
    let expiresIn: Double?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case expiresIn = "expires_in"
    }
}

private struct NameDTO: Decodable {
    let zh: String?
    let en: String?

    enum CodingKeys: String, CodingKey {
        case zh = "Zh_tw"
        case en = "En"
    }
}

private struct PositionDTO: Decodable {
    let lat: Double?
    let lon: Double?

    enum CodingKeys: String, CodingKey {
        case lat = "PositionLat"
        case lon = "PositionLon"
    }
}

private struct StationDTO: Decodable {
    let stationID: String
    let name: NameDTO?
    let position: PositionDTO?

    enum CodingKeys: String, CodingKey {
        case stationID = "StationID"
        case name = "StationName"
        case position = "StationPosition"
    }
}

private struct StopTimeDTO: Decodable {
    let arrivalTime: String?
    let departureTime: String?

    enum CodingKeys: String, CodingKey {
        case arrivalTime = "ArrivalTime"
        case departureTime = "DepartureTime"
    }
}

private struct TrainInfoDTO: Decodable {
    let trainNo: String
    let endingStationName: NameDTO?

    enum CodingKeys: String, CodingKey {
        case trainNo = "TrainNo"
        case endingStationName = "EndingStationName"
    }
}

private struct ODTrainDTO: Decodable {
    let trainDate: String?
    let info: TrainInfoDTO
    let origin: StopTimeDTO
    let destination: StopTimeDTO

    enum CodingKeys: String, CodingKey {
        case trainDate = "TrainDate"
        case info = "DailyTrainInfo"
        case origin = "OriginStopTime"
        case destination = "DestinationStopTime"
    }
}

private struct AlertDTO: Decodable {
    let title: String?
    let description: String?

    enum CodingKeys: String, CodingKey {
        case title = "Title"
        case description = "Description"
    }
}

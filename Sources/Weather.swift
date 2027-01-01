import Foundation

/// For the optional Settings control only. The web page cannot supply an
/// endpoint, headers, device location, model configuration or project data.
@MainActor final class WeatherService {
    struct Failure: LocalizedError {
        let message:String
        init(_ message:String) { self.message=message }
        var errorDescription:String? {message}
    }
    private struct Locations:Decodable {
        struct Place:Decodable {
            let name:String
            let admin1,country:String?
            let latitude,longitude:Double
        }
        let results:[Place]?
    }
    private struct Forecast:Decodable {
        struct Reading:Decodable {
            let time,weather_code:Int
            let wind_speed_10m,wind_gusts_10m,precipitation,snowfall,temperature_2m:Double
        }
        let current:Reading
        let current_units:[String:String]
    }

    typealias Fetch = @Sendable (URL) async throws -> Data
    private let fetch:Fetch
    private var pending:Task<Data,Error>?
    private var generation=0
    private var requests=[TimeInterval]()
    private static let unavailable=Failure("Weather is unavailable. Try again later.")
    private static let invalidPlace=Failure("Choose a city from the search results.")

    nonisolated init(fetch:@escaping Fetch={try await WeatherDownload.load($0)}) {
        self.fetch=fetch
    }
    func cancel() {
        generation &+= 1
        pending?.cancel()
        pending=nil
    }

    private func load<T:Decodable>(_ type:T.Type,endpoint:String,items:[URLQueryItem]) async throws -> T {
        try Task.checkCancellation()
        let now=ProcessInfo.processInfo.systemUptime
        requests.removeAll{now-$0>=60}
        guard requests.count<20 else {throw Failure("Wait a minute before looking up another location.")}
        guard var parts=URLComponents(string:endpoint) else {throw Self.unavailable}
        parts.queryItems=items
        guard let url=parts.url else {throw Self.unavailable}
        requests.append(now)
        cancel()
        let stamp=generation
        let job=Task { [fetch] in try await fetch(url) }
        pending=job
        defer {if generation==stamp {pending=nil}}
        do {
            let data=try await withTaskCancellationHandler(operation:{try await job.value},onCancel:{job.cancel()})
            guard generation==stamp,!job.isCancelled,!Task.isCancelled else {throw CancellationError()}
            guard data.count<=WeatherDownload.limit else {throw Self.unavailable}
            return try JSONDecoder().decode(type,from:data)
        } catch {
            if generation != stamp || job.isCancelled || Task.isCancelled {throw CancellationError()}
            // Do not expose raw responses, the query URL or location in errors.
            throw Self.unavailable
        }
    }

    private static func rounded(_ value:Double)->Double {(value*100).rounded()/100}
    func search(_ value:Any?) async throws -> [[String:Any]] {
        let allowed=CharacterSet.letters.union(.nonBaseCharacters).union(.decimalDigits)
            .union(CharacterSet(charactersIn:" -.,'’·()"))
        guard let raw=value as? String,raw.utf8.count<=320,
              case let name=raw.trimmingCharacters(in:.whitespaces), (2...80).contains(name.count),
              name.unicodeScalars.allSatisfy(allowed.contains),name.rangeOfCharacter(from:.letters) != nil
        else {throw Failure("Enter a town or city name of 2 to 80 characters.")}
        let data=try await load(Locations.self,endpoint:"https://geocoding-api.open-meteo.com/v1/search",items:[
            .init(name:"name",value:name),.init(name:"count",value:"8"),
            .init(name:"language",value:"en"),.init(name:"format",value:"json")])
        var places=[[String:Any]]()
        for p in (data.results ?? []).prefix(8) {
            guard (-90...90).contains(p.latitude),(-180...180).contains(p.longitude),!p.name.isEmpty else {continue}
            var labels=[String]()
            for part in [p.name,p.admin1,p.country].compactMap({$0}) where !part.isEmpty && !labels.contains(part) {
                labels.append(part)
            }
            let label=labels.joined(separator:", ")
            guard label.count<=180,label.rangeOfCharacter(from:.controlCharacters.union(.newlines))==nil,
                  label.rangeOfCharacter(from:CharacterSet(charactersIn:"<>"))==nil else {continue}
            places.append(["name":label,"latitude":Self.rounded(p.latitude),"longitude":Self.rounded(p.longitude)])
        }
        return places
    }

    private static func coordinate(_ value:Any?,limit:Double) throws -> String {
        guard let number=value as? NSNumber,CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite,abs(number.doubleValue)<=limit else {throw invalidPlace}
        return String(rounded(number.doubleValue))
    }
    func current(latitude:Any?,longitude:Any?) async throws -> [String:Any] {
        let lat=try Self.coordinate(latitude,limit:90),lon=try Self.coordinate(longitude,limit:180)
        let fields="weather_code,wind_speed_10m,wind_gusts_10m,precipitation,snowfall,temperature_2m"
        let data=try await load(Forecast.self,endpoint:"https://api.open-meteo.com/v1/forecast",items:[
            .init(name:"latitude",value:lat),.init(name:"longitude",value:lon),.init(name:"current",value:fields),
            .init(name:"timeformat",value:"unixtime"),.init(name:"forecast_days",value:"1"),
            .init(name:"temperature_unit",value:"celsius"),.init(name:"wind_speed_unit",value:"kmh"),
            .init(name:"precipitation_unit",value:"mm")])
        let r=data.current,u=data.current_units
        guard u["wind_speed_10m"]=="km/h",u["wind_gusts_10m"]=="km/h",u["precipitation"]=="mm",
              u["snowfall"]=="cm",u["temperature_2m"]=="°C",u["time"]=="unixtime",
              (0...99).contains(r.weather_code),(0...600).contains(r.wind_speed_10m),
              (0...600).contains(r.wind_gusts_10m),(0...2000).contains(r.precipitation),
              (0...1000).contains(r.snowfall),(-110...70).contains(r.temperature_2m),
              (-1800...7200).contains(Date().timeIntervalSince1970-Double(r.time)) else {throw Self.unavailable}
        return ["code":r.weather_code,"wind":r.wind_speed_10m,"gust":r.wind_gusts_10m,
                "precipitation":r.precipitation,"snowfall":r.snowfall,"temperature":r.temperature_2m,"time":r.time]
    }
}

private final class WeatherDownload:NSObject,URLSessionTaskDelegate,Sendable {
    static let limit=32768
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func load(_ url:URL) async throws -> Data {
        try Task.checkCancellation()
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false
        config.httpCookieStorage=nil
        config.urlCredentialStorage=nil
        config.urlCache=nil
        config.timeoutIntervalForRequest=8
        config.timeoutIntervalForResource=12
        let client=URLSession(configuration:config,delegate:WeatherDownload(),delegateQueue:nil)
        defer {client.invalidateAndCancel()}
        let (bytes,response)=try await client.bytes(from:url)
        guard let http=response as? HTTPURLResponse,http.url==url,http.statusCode==200,
              http.mimeType=="application/json",http.expectedContentLength<=Int64(limit) else {
            throw URLError(.badServerResponse)
        }
        var data=Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count<limit else {throw URLError(.dataLengthExceedsMaximum)}
            data.append(byte)
        }
        return data
    }
}

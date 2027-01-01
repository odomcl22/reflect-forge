import Foundation

/// Normal runs are offline. --live uses only the public city of Toronto.
@main @MainActor struct WeatherTests {
    struct Failed: Error {let reason:String}
    static var count=0
    static func check(_ valid:Bool,_ reason:String) throws {
        guard valid else {throw Failed(reason:reason)}
        count+=1
    }
    static func rejected(_ reason:String,_ job:() async throws -> Void) async throws {
        do {try await job()} catch {count+=1;return}
        throw Failed(reason:reason)
    }
    actor Calls {
        var urls=[URL]()
        func append(_ url:URL) {urls.append(url)}
    }
    static func main() async {
        do {
            if CommandLine.arguments.contains("--live") {try await live();return}
            try await offline()
            print("PASS",count,"weather checks for optional city lookup, fixed endpoints, rounding, data validity, cancellation and request limits")
        } catch {
            print("FAIL weather check",error)
            exit(1)
        }
    }
    static func live() async throws {
        let service=WeatherService()
        let cities=try await service.search("Toronto")
        guard let city=cities.first(where:{($0["name"] as? String)?.contains("Ontario")==true}) else {
            throw Failed(reason:"Toronto missing from the test results.")
        }
        let result=try await service.current(latitude:city["latitude"],longitude:city["longitude"])
        try check(JSONSerialization.isValidJSONObject(result) && result.count==7,"Unexpected live fields")
        print("PASS fixed Open-Meteo endpoints with a Toronto test lookup and current metric conditions.")
    }

    static func offline() async throws {
        let calls=Calls()
        let now=Int(Date().timeIntervalSince1970)
        let places="""
        {"results":[{"name":"Québec","admin1":"Québec","country":"Canada","latitude":46.81389,"longitude":-71.20833,"id":99},
          {"name":"Québec","admin1":"Another region","country":"France","latitude":48,"longitude":1},
          {"name":"Fake","latitude":-91,"longitude":42},{"name":"<tag>","latitude":50,"longitude":-30}]}
        """
        let valid="""
        {"current_units":{"time":"unixtime","wind_speed_10m":"km/h","wind_gusts_10m":"km/h","precipitation":"mm","snowfall":"cm","temperature_2m":"°C"},
         "current":{"time":\(now),"weather_code":63,"wind_speed_10m":18,"wind_gusts_10m":33.1,"precipitation":1.3,"snowfall":0,"temperature_2m":4.6}}
        """
        let service=WeatherService { url in
            await calls.append(url)
            return Data((url.path=="/v1/search" ? places:valid).utf8)
        }
        try check(await calls.urls.isEmpty,"Traffic before opt-in")
        for term in ["","  ","a","222","https://example.com","foo=bar","a\nb","A&country=x",String(repeating:"x",count:81)] {
            try await rejected("Invalid city") {_=try await service.search(term)}
        }
        for value:Any in [Bool(true),91,Double.nan,Double.infinity,"Toronto",NSNull()] {
            try await rejected("Invalid coordinate") {_=try await service.current(latitude:value,longitude:0)}
        }
        try await rejected("Invalid longitude") {_=try await service.current(latitude:0,longitude:-181)}
        try check(await calls.urls.isEmpty,"Unvalidated input reached transport")
        let cities=try await service.search("  Québec  ")
        try check(cities.count==2 && cities[0]["name"] as? String=="Québec, Canada" &&
                  cities[1]["name"] as? String=="Québec, Another region, France","Labels")
        try check(cities[0]["latitude"] as? Double==46.81 && cities[0]["longitude"] as? Double == -71.21,"Precision")
        try check(cities[0].count==3 && JSONSerialization.isValidJSONObject(cities),"Unexpected metadata")
        let result=try await service.current(latitude:46.81389,longitude:-71.20833)
        try check(result["code"] as? Int==63 && result["gust"] as? Double==33.1 && result["time"] as? Int==now &&
                  result["wind"] as? Double==18 && result["snowfall"] as? Double==0 && result["temperature"] as? Double==4.6 &&
                  result["precipitation"] as? Double==1.3 && result.count==7 && JSONSerialization.isValidJSONObject(result),"Metric fields")
        let urls=await calls.urls
        try check(urls.count==2 && urls.allSatisfy{$0.scheme=="https" && $0.fragment==nil && $0.user==nil},"HTTPS")
        try check(urls[0].host=="geocoding-api.open-meteo.com" && urls[0].path=="/v1/search" &&
                  urls[0].query?.contains("Qu%C3%A9bec")==true,"Geocode destination")
        try check(urls[1].host=="api.open-meteo.com" && urls[1].path=="/v1/forecast" &&
                  urls[1].query?.contains("latitude=46.81&longitude=-71.21&")==true &&
                  urls[1].query?.contains("Qu")==false,"Unrounded coordinates or city name in forecast")
        let missing=WeatherService {_ in Data("{}".utf8)}
        try check(try await missing.search("Nowhere").isEmpty,"Empty search")
        for bad in ["{}",String(repeating:" ",count:32769)+valid,valid.replacingOccurrences(of:"km/h",with:"mph"),
                    valid.replacingOccurrences(of:"33.1",with:"-1"),valid.replacingOccurrences(of:"63,",with:"999,"),
                    valid.replacingOccurrences(of:String(now),with:String(now-10800))] {
            let mock=WeatherService {_ in Data(bad.utf8)}
            try await rejected("Invalid reading accepted") { _=try await mock.current(latitude:0,longitude:0) }
        }
        let slow=Calls()
        let cancellable=WeatherService { url in
            await slow.append(url)
            if url.path=="/v1/search" {try? await Task.sleep(for:.milliseconds(500))}
            return Data((url.path=="/v1/search" ? places:valid).utf8)
        }
        let first=Task {try await cancellable.search("Toronto")}
        while await slow.urls.isEmpty {await Task.yield()}
        let fresh=try await cancellable.current(latitude:0,longitude:0)
        try check(fresh["code"] as? Int==63,"New request canceled")
        try await rejected("Late search replaced new request") { _=try await first.value }
        let second=Task {try await cancellable.search("Toronto")}
        while await slow.urls.count<3 {await Task.yield()}
        cancellable.cancel()
        try await rejected("Canceled request returned a result") { _=try await second.value }
        let counted=Calls()
        let limited=WeatherService { url in await counted.append(url);return Data("{}".utf8) }
        for _ in 0..<20 {_=try await limited.search("Test")}
        try await rejected("Rate cap") {_=try await limited.search("Test")}
        try check(await counted.urls.count==20,"Extra requests")
    }
}

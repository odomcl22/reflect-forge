import Foundation

/// External listing prices are already round trips. This contract is
/// intentionally separate from Etihad's per-direction Basic fare cards.
struct FareListing:Decodable {
    let state:String, date:String?, offers:[FareOffer]?, minUSD:Double?, more:Bool?
    let flights:[FareScreen.Summary]?, usd:Double?, lowestUSD:Double?, cabinOnly:Bool?
    struct Expanded:Decodable {
        let id:String, expanded:Bool?, legs:[FareScreen.Leg]?, layoverMinutes:Int?
    }
    let details:[Expanded]?
    let retryable:Bool?
    enum CodingKeys:String,CodingKey {case state,date,offers,minUSD,more,flights,usd,lowestUSD,cabinOnly,retryable}
    init(from decoder:Decoder)throws {
        let data=try decoder.container(keyedBy:CodingKeys.self)
        state=try data.decode(String.self,forKey:.state)
        date=try data.decodeIfPresent(String.self,forKey:.date)
        offers=try data.decodeIfPresent([FareOffer].self,forKey:.offers)
        details=try data.decodeIfPresent([Expanded].self,forKey:.offers)
        minUSD=try data.decodeIfPresent(Double.self,forKey:.minUSD)
        more=try data.decodeIfPresent(Bool.self,forKey:.more)
        retryable=try data.decodeIfPresent(Bool.self,forKey:.retryable)
        flights=try data.decodeIfPresent([FareScreen.Summary].self,forKey:.flights)
        usd=try data.decodeIfPresent(Double.self,forKey:.usd)
        lowestUSD=try data.decodeIfPresent(Double.self,forKey:.lowestUSD)
        cabinOnly=try data.decodeIfPresent(Bool.self,forKey:.cabinOnly)
    }

    func cards(_ q:FareQuery,out:Bool)throws->[FareOffer]{
        guard state==(out ? "outbound":"return"),date==(out ? q.start:q.end),let offers,offers.count<=100 else {
            throw FareError("Google Flights did not confirm the requested dates.")
        }
        let cards=offers.filter{$0.validCard && $0.origin==(out ? q.from:q.to) && $0.destination==(out ? q.to:q.from)}.sorted(by:FareOffer.ordered)
        guard let first=cards.first,Set(cards.map(\.id)).count==cards.count,let minUSD,first.usd==minUSD else {
            throw FareError("Google Flights did not show an unambiguous lowest Etihad result for these dates.")
        }
        return cards
    }
    func expanded(_ pick:FareOffer,_ q:FareQuery,out:Bool)throws->FareSegment?{
        guard let row=offers?.first(where:{$0.id==pick.id}),let extra=details?.first(where:{$0.id==pick.id}),
              extra.expanded==true,let legs=extra.legs,let connection=extra.layoverMinutes else {return nil}
        guard date==(out ? q.start:q.end),row.valid,row.flights.allSatisfy({$0.hasPrefix("EY")}),
              row.usd==pick.usd,row.origin==pick.origin,row.destination==pick.destination,
              row.departure==pick.departure,row.arrival==pick.arrival,row.days==pick.days,
              row.minutes==pick.minutes,row.stops==pick.stops else {throw FareError("The expanded Etihad row changed.")}
        return try FareSegment(row,out ? q.start:q.end,legs:legs,connection:connection,cabinOnly:false)
    }
    // If a seller summary fails after both live flight cards have been
    // checked, preserve the comparison price separately. It is never counted
    // as a verified airline quote, either in the UI or by the live test.
    static func comparisonOnly(_ q:FareQuery,_ out:FareSegment,_ back:FareSegment)throws->String {
        guard out.day==q.start,back.day==q.end,
              out.offer.origin==q.from,out.offer.destination==q.to,back.offer.origin==q.to,back.offer.destination==q.from,
              out.offer.usd==back.offer.usd else {throw FareError("The two displayed round-trip amounts did not agree.")}
        let price=String(format:"%.2f",locale:Locale(identifier:"en_US_POSIX"),back.offer.usd)
        return """
        **USD \(price) round trip on Google Flights** · The two Etihad flight cards showed this total for one adult in economy. I could not verify the airline’s final price.

        **Outbound · \(q.start) · \(out.offer.duration)**

        \(out.lines)

        **Return · \(q.end) · \(back.offer.duration)**

        \(back.lines)

        All times are local. [Check the listings](\(q.comparison.absoluteString)) before relying on this fare. Nothing was booked.
        """
    }

    func receipt(_ q:FareQuery,_ out:FareSegment,_ back:FareSegment)throws->String{
        guard state=="summary",out.day==q.start,back.day==q.end,
              out.offer.origin==q.from,out.offer.destination==q.to,back.offer.origin==q.to,back.offer.destination==q.from,
              let flights,flights.count==2,flights[0].matches(out.offer,q.start),flights[1].matches(back.offer,q.end),
              let usd,usd>0,abs(out.offer.usd-back.offer.usd)<0.01,abs(usd-back.offer.usd)<0.01 else{
            throw FareError("The Etihad booking option did not match both selected flights and their displayed round-trip price.")
        }
        func price(_ value:Double)->String {String(format:value.rounded()==value ? "%.0f":"%.2f",locale:Locale(identifier:"en_US_POSIX"),value)}
        let bags=cabinOnly==true ? " No checked bag included." : ""
        var reseller=""
        if let low=lowestUSD,low>0,low<usd {
            reseller="\n\nGoogle Flights also listed a lower total of USD \(price(low)) for this itinerary through other sellers."
        }
        return """
        **USD \(price(usd)) round trip** · Lowest Etihad airline option I verified on Google Flights. Economy for one adult, including required taxes and fees.\(bags)\(reseller)

        **Outbound · \(q.start) · \(out.offer.duration)**

        \(out.lines)

        **Return · \(q.end) · \(back.offer.duration)**

        \(back.lines)

        All times are local. Etihad’s own results page stalled. [Google Flights](\(q.comparison.absoluteString)) showed these flights and the Etihad price. [Check with Etihad](\(q.address.absoluteString)) before purchasing. Nothing was booked.
        """
    }
}

extension FareListing {
    @MainActor static func choose(_ options:[FareOffer],label:String,ask:(String)async throws->String)async throws->FareOffer {
        guard !options.isEmpty else {throw FareError("No matching offers.")}
        // Label by clock time, independent of the host's price ordering.
        // Reject an incorrect answer even if the model names a valid row.
        let labels=Array("ABCDEFGH").map(String.init)
        let rows=Array(options.prefix(labels.count)).sorted{a,b in
            a.departure==b.departure ? a.arrival<b.arrival : a.departure<b.departure
        }
        var choice:FareOffer?
        for attempt in 0...1 {
            let candidates=attempt==0 ? rows : rows.filter{$0.usd==options[0].usd}
            let facts=zip(labels,candidates).map{letter,o in
                "\(letter) USD \(o.usd) \(o.minutes) minutes, \(o.departure) to \(o.arrival)"
            }.joined(separator:"\n")
            let instruction=attempt==0 ? "Choose the lowest USD price. If prices tie, choose the shortest duration." :
                "These prices are tied for cheapest. Choose the fewest minutes."
            let answer=try await ask(instruction+" Reply with ONLY the single option letter.\n"+facts)
            if let i=labels.firstIndex(of:answer),i<candidates.count,candidates[i].usd==options[0].usd,
               candidates[i].minutes==options[0].minutes {choice=candidates[i];break}
        }
        guard let pick=choice else {throw FareError("The model did not verify the lowest \(label) price and duration.")}
        return pick
    }
}

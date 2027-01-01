import Foundation

struct ProposalControl {
    let slot:String
    let op:String
    let label:String
    let matched:Bool
    let position:String
}

/// Suggest an unordered scope for review. Screen content supplies candidate
/// labels and locations only. All values and checks must come from the goal.
struct LiveProposal {
    let selected:[Int:String]
    let expected:[String:String]

    init(goal:String,controls:[ProposalControl],slots:Set<String>) {
        let empty=([Int:String](),[String:String]())
        guard !slots.isEmpty,slots.isSubset(of:["A","B","W"]),goal.utf8.count<=1280,
              let text=ProposalText(goal) else {(selected,expected)=empty;return}

        // Keep every candidate for ambiguity checks, including controls which
        // lack visual confirmation. Do not silently switch to a different app.
        var inputs=[Int:String](), checks=[String:String]()
        var conflict=Set<String>(),last:String?
        for sentence in text.sentences {
            var assigning=false
            for clause in sentence {
                let continued=assigning
                assigning=false
                if let check=Self.groups(#"^(?:([ABW]) should (?:show|display|read)|verify|expect|check for) (.+)$"#,clause) {
                    let slot=check[0].isEmpty ? (last ?? (slots.count==1 ? slots.first:nil)):check[0].uppercased()
                    guard let slot,slots.contains(slot) else {continue}
                    guard let value=text.value(check[1]),checks[slot]==nil,
                          let plan=try? WorkspacePlan(goal:goal,scope:slot+" see "+value,selected:[slot]),
                          plan.expected[slot]?.utf8.elementsEqual(value.utf8)==true else {
                        conflict.insert(slot);continue
                    }
                    checks[slot]=value
                    continue
                }
                last=nil
                let binding=Self.groups(#"^(?:in )?([ABW])[:,]? (.+)$"#,clause)
                let slot=binding?.first?.uppercased(),request=binding?[1] ?? clause
                let value:String?,label:String
                if let set=Self.groups(#"^(set |fill )?(.+?) (?:to|with) (.+)$"#,request),
                   !set[0].isEmpty || continued {
                    guard let literal=text.value(set[2]) else {continue}
                    label=set[1];value=literal;assigning=true
                } else if let type=Self.groups(#"^(?:type|enter) (.+?) (?:in|into) (.+)$"#,request) {
                    guard let literal=text.value(type[0]) else {continue}
                    label=type[1];value=literal
                } else if let press=Self.groups(#"^(?:open|show|press|click|select|choose) (.+)$"#,request) {
                    label=press[0];value=nil
                } else {continue}
                let op=value==nil ? "press":"type"
                guard let index=text.match(label,op:op,slot:slot,slots:slots,controls:controls) else {continue}
                let c=controls[index]
                let row=c.slot+" "+op+" "+c.label+(value.map{":"+$0} ?? "")
                guard let plan=try? WorkspacePlan(goal:goal,scope:row+"\n"+c.slot+" see Checked",selected:[c.slot]),
                      plan.actions.count==1,let step=plan.actions.first,step.label==c.label,
                      step.value.utf8.elementsEqual((value ?? "").utf8) else {continue}
                // A second request for the same control is not an instruction
                // to replace a previously proposed value or replay a click.
                guard inputs[index]==nil else {(selected,expected)=empty;return}
                inputs[index]=value ?? ""
                last=c.slot
            }
        }
        guard inputs.count<=10 else {(selected,expected)=empty;return}
        for slot in slots {
            if conflict.contains(slot) {checks[slot]=nil;continue}
            let indices=inputs.keys.filter{controls[$0].slot==slot}
            // A single field can be verified by its exact inserted text.
            // Using this shortcut alongside a press could finish too early.
            if checks[slot]==nil,indices.count==1,let i=indices.first,controls[i].op=="type" {
                checks[slot]=inputs[i]
            }
        }
        selected=inputs
        expected=checks
    }

    fileprivate static func groups(_ pattern:String,_ text:String)->[String]? {
        guard let regex=try? NSRegularExpression(pattern:pattern,options:.caseInsensitive),
              let match=regex.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) else {return nil}
        return (1..<match.numberOfRanges).map {
            guard let range=Range(match.range(at:$0),in:text) else {return ""}
            return String(text[range])
        }
    }
}

private struct ProposalText {
    private var quotes=[String:String]()
    let sentences:[[String]]

    init?(_ goal:String) {
        guard DesktopPolicy.printable(goal),!DesktopPolicy.sensitive(goal),
              !goal.contains("#"),!goal.contains("<|"),PreviewPixels.clean(goal,maxScalars:320)==goal else {return nil}
        // Shield literals before scanning verbs or conjunctions. A quoted
        // status such as “Open Preview and press Next” remains one value.
        var raw="",rest=goal[...]
        let pairs: [Character:Character]=["\"":"\"","“":"”","‘":"’","'":"'"]
        while let ch=rest.popFirst() {
            if (ch=="'" || ch=="’"),raw.last?.isLetter==true,rest.first?.isLetter==true {
                raw.append(ch);continue
            }
            if let end=pairs[ch] {
                guard let stop=rest.firstIndex(of:end) else {return nil}
                let value=String(rest[..<stop]),key="#"+String(quotes.count)+"#"
                guard !value.isEmpty,value.trimmingCharacters(in:.whitespaces)==value else {return nil}
                quotes[key]=value;raw+=key
                rest=rest[rest.index(after:stop)...]
            } else if ch=="”" || ch=="’" {return nil}
            else {raw.append(ch)}
        }
        guard raw.range(of:#"(?i)\b(no|not|never|avoid|skip|ignore|without|except|exclude|instead|rather|unless|if|when|maybe|either|or|but|only|before|after|cannot|neither|nor|(?:do|did|does|would|should|ca|wo|must|is|are|was|could|has|have|will)n['’]?t)\b|\?"#,options:.regularExpression)==nil else {return nil}
        let parts=raw.replacingOccurrences(of:#"[.!;]+(?:\s+|$)"#,with:"\n",options:.regularExpression)
        sentences=parts.split(separator:"\n").map { part in
            let line=part.replacingOccurrences(of:#"(?i)(?:,\s*|\s+)(?:(?:and|then)\s+)+(?:please\s+)?"#,with:"\n",options:.regularExpression)
            return line.split(separator:"\n").map{
                $0.trimmingCharacters(in:.whitespaces).replacingOccurrences(of:#"(?i)^please +"#,with:"",options:.regularExpression)
            }
        }
    }

    func value(_ source:String)->String? {
        if let literal=quotes[source] {return literal}
        // Multiple words require quotes. Never truncate a longer phrase.
        guard source.range(of:#"^[\p{L}\p{N}][\p{L}\p{M}\p{N}._-]*$"#,options:.regularExpression) != nil else {return nil}
        return source
    }

    func match(_ phrase:String,op:String,slot:String?,slots:Set<String>,controls:[ProposalControl])->Int? {
        let body=phrase.replacingOccurrences(of:#"(?i)^the +"#,with:"",options:.regularExpression)
        let quoted=quotes[body]
        let name=LiveVision.normalized(quoted ?? body)
        var names:Set<String>=[name]
        var position:String?
        if quoted==nil {
            if let parts=LiveProposal.groups(#"^(.+) (?:REPORT|BUTTON|FIELD|PANEL|TILE|VIEW|OPTION)$"#,name) {names.insert(parts[0])}
            if let place=names.first(where:{$0.range(of:#"^(?:(?:TOP|UPPER|MIDDLE|BOTTOM|LOWER)[ -](?:LEFT|RIGHT|CENTER)|CENTER)$"#,options:.regularExpression) != nil}) {
                guard op=="press" else {return nil}
                position=place.lowercased().replacingOccurrences(of:"-",with:" ").replacingOccurrences(of:"upper",with:"top").replacingOccurrences(of:"lower",with:"bottom").replacingOccurrences(of:"middle center",with:"center")
            }
        }
        let matches=controls.indices.filter { i in
            let c=controls[i]
            guard slots.contains(c.slot),slot==nil || slot==c.slot,c.op==op else {return false}
            if let position {return c.position==position}
            return names.contains(LiveVision.normalized(c.label))
        }
        guard matches.count==1,let i=matches.first,controls[i].matched else {return nil}
        let c=controls[i]
        guard controls.filter({$0.slot==c.slot && LiveVision.normalized($0.label)==LiveVision.normalized(c.label)}).count==1 else {return nil}
        return i
    }
}

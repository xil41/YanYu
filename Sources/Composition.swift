import Foundation

/// UI-independent preedit state. All offsets passed to the host use UTF-16.
/// PinyinCandidate.consumed counts characters in the *remaining* keystrokes.
final class Composition {
    private let engine: PinyinEngine
    private let lexicon: PersonalLexicon?
    var allowLearning = true
    var corrections:CorrectionModel?
    var typoHistory:TypoHistory?
    private(set) var repairs=[Repair]()
    private var contextualWord=false
    private(set) var unadapted:String?
    private var committed=CommitContext()
    var hasContext:Bool {!committed.isEmpty}
    var priorText:String {committed.transmitted}
    // Re-evaluate only when this editor's confirmed context changes. A Boolean
    // is sufficient. Never hold an extra copy of the previous field's text.
    private var shareable: Bool?
    var exportablePrior:String {
        guard !committed.transmitted.isEmpty else {return ""}
        if let shareable {return shareable ? committed.transmitted : ""}
        let result = CommitContext.exportable(committed.transmitted)
        shareable = !result.isEmpty
        return result
    }
    var localHistory:String {committed.tail}
    func rememberSpace() {shareable=nil;committed.space()}
    func remember(_ text:String) {shareable=nil;style.note(text);committed.record(text)}
    func clearContext() {shareable=nil;committed.reset();style.reset();literalVotes.removeAll(keepingCapacity:true)}
    private var suggested = Set<String>()
    private let pageSize = 5
    private let latinCache=EnglishSpacing.Lookups()
    // Keep at most the leading Chinese span while extending a mixed phrase.
    // Personalization and boundaries are still evaluated for every key.
    private var leadingSpan:(String,[PinyinCandidate])?
    private let prefixCache = PinyinEngine.PrefixCache()
    var style=InputStyle()
    private var literalVotes=[Int]()
    private lazy var nova=Nova()
    private(set) var literalOverlay=false
    // This flag is a local precondition only. Session verifies the opt-in,
    // the exact syllable match, input origin, rate and sensitive markers.
    var abbreviatedForAI:Bool {
        guard !style.codeApp,!style.literalCue,!style.technical,style.level>=0,
              (4...32).contains(raw.utf8.count),
              !englishEnd,!voice,!pendingSpace,mayConvertWhole,
              (literalVotes.isEmpty || !literalVotes.contains(raw.hashValue)),let top=choices.first,
              top.text.unicodeScalars.allSatisfy({ (0x3400...0x9fff).contains($0.value) }),
              raw.utf8.allSatisfy({(97...122).contains($0)}),
              !engine.isFullPinyin(Array(raw.utf8)) else {return false}
        return Nova.shape(raw) <= (raw.utf8.count<=5 ? -35 : -12) && !hasPersonalChoice
    }
    private var choices: [PinyinCandidate] = []
    private(set) var expanded=false
    var pageNumber:Int {pageStart/pageSize}
    var numberOfPages:Int {(choices.count+pageSize-1)/pageSize}
    var gridStart:Int {pageNumber/5*5}
    var grid:[String] {choices.dropFirst(gridStart*pageSize).prefix(25).map(\.text)}
    var selectedText:String {choices.indices.contains(highlight) ? choices[highlight].text : ""}
    var canCommitSelection:Bool {
        !raw.isEmpty && choices.indices.contains(highlight) && choices[highlight].consumed == raw.count
    }
    // Choices are unique by text. Use the full value before the grid shortens it.
    func isGPTCandidate(_ text:String) -> Bool {
        !suggested.isEmpty && suggested.contains(text)
    }
    func extendWordList() {
        guard !voice,!choosingWords,numberOfPages==1,canBrowseWords else{return}
        let words=engine.wordChoices(for:raw)
        var seen=Set(choices.map(\.text))
        let more=words.filter{seen.insert($0.text).inserted}
        if !more.isEmpty {
            savedCandidates=(choices,highlight,suggested)
            choices.append(contentsOf:more)
        }
    }
    func showGrid(_ visible:Bool) {
        if visible && !voice && !choices.isEmpty {
            expanded=true
        } else {expanded=false}
    }
    func movePage(_ delta:Int, keepingColumn:Bool=false) {
        let target=max(0,min(numberOfPages-1,pageNumber+delta))
        if target != pageNumber {
            let col=keepingColumn ? selected : 0
            highlight=min(target*pageSize+col,choices.count-1)
        }
    }
    func selectInGrid(_ local:Int) -> Int? {
        let start=gridStart*pageSize
        guard expanded, (0..<25).contains(local),choices.indices.contains(start+local) else{return nil}
        highlight=start+local
        return selected
    }
    private var savedCandidates:([PinyinCandidate],Int,Set<String>)?
    var choosingWords:Bool {savedCandidates != nil}
    var canBrowseWords:Bool {
        guard !voice,let first=raw.utf8.first else{return false}
        return (97...122).contains(first) && (choices.count>1 || raw.utf8.count>1)
    }
    @discardableResult func browseWords() -> Bool {
        if let (page,index,sources)=savedCandidates {
            choices=page;highlight=index;suggested=sources;savedCandidates=nil
            return true
        }
        guard canBrowseWords else{return false}
        let words=engine.wordChoices(for:raw)
        guard !words.isEmpty else{return false}
        savedCandidates=(choices,highlight,suggested)
        // This replaces the list with dictionary entries, unlike extendWordList.
        suggested.removeAll()
        highlight=0
        choices=words
        return true
    }
    private var highlight = 0
    private var position = 0
    // Mid-buffer edits skip end-only decoding. Reconcile exactly once on
    // returning to the end without disturbing manual or remote selections.
    private var editedInside = false
    private var parts: [(keys: String, text: String)] = []
    private var undoSelection = false
    // Set only for a separator inserted with plain Space at the end. It is
    // reversible and never commits a prefix while the user is still typing.
    private var pendingSpace = false
    private var englishEnd = false
    private var recent: [(keys: String, text: String)] = []
    private(set) var raw = ""
    private(set) var voice = false
    var aliases: [String: String] = [:] {
        didSet {
            shortcuts = Self.index(aliases)
            if !voice && !isEmpty { refresh() }
        }
    }

    init(engine: PinyinEngine, lexicon: PersonalLexicon? = nil) {
        self.engine = engine
        self.lexicon = lexicon
    }

    var isEmpty: Bool { raw.isEmpty }
    private var prefix: String { parts.isEmpty ? "" : parts.reduce("") { Self.join($0, $1.text) } }
    var marked: String { voice && choices.indices.contains(highlight) ? choices[highlight].text : (parts.isEmpty ? raw : prefix + raw) }
    var caret: Int {
        if voice {return marked.utf16.count}
        if parts.isEmpty && position==raw.utf8.count {return position}
        return prefix.utf16.count + raw.prefix(position).utf16.count
    }
    var selected: Int { highlight % pageSize }
    private var pageStart: Int { highlight - selected }
    var pageHead: String? { choices.indices.contains(pageStart) ? choices[pageStart].text : nil }
    var page: [String] { choices.dropFirst(pageStart).prefix(pageSize).map(\.text) }
    var mayConvertWhole:Bool {
        !voice && !expanded && !choosingWords && !pendingSpace && parts.isEmpty && position == raw.count && highlight == 0
            && choices.first?.consumed == raw.count
    }
    var hasPersonalChoice:Bool {
        if !aliases.isEmpty && (aliases[raw] != nil || aliases.keys.contains(where:raw.contains)) { return true }
        guard allowLearning else { return false }
        return recent.contains(where: { raw.hasPrefix($0.keys) })
            || lexicon?.preferred(for:raw) != nil || lexicon?.prefix(for:raw) != nil
    }
    var protectedReading:Bool {
        guard mayConvertWhole, !hasPersonalChoice,let first=choices.first else {return true}
        return first.text.count <= 4 && engine.isWord(first.text,for:raw)
    }
    var hasPreviousPage: Bool { pageStart > 0 }
    var hasNextPage: Bool { pageStart + pageSize < choices.count }
    var pageLabel: String {
        choices.isEmpty ? "" : "\(pageStart / pageSize + 1)/\((choices.count + pageSize - 1) / pageSize)"
    }

    func type(_ ch: Character) {
        guard !voice else{return}
        if let c=ch.asciiValue,(32...126).contains(c),position==raw.utf8.count {
            // Position counts Characters. Equality with the byte length
            // proves both an ASCII prefix and an insertion at its end.
            raw.append(ch)
            position+=1
        } else {
            guard !ch.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else{return}
            raw.insert(ch, at:raw.index(raw.startIndex,offsetBy:position))
            position=min(position+1,raw.count)
        }
        pendingSpace=false
        undoSelection = false
        refresh()
    }

    /// Keep an English word boundary in the *same* marked composition.
    /// A second Space accepts the phrase without the pending trailing space.
    func continueEnglish() -> Bool {
        guard !voice, !choosingWords, !raw.isEmpty, highlight == 0 else { return false }
        if pendingSpace && position == raw.count && raw.last == " " {
            backspace()
            return false
        }
        guard position > 0 else { return false }
        let atEnd = position == raw.utf8.count || position == raw.count
        if atEnd {
            guard englishEnd else { return false }
        } else {
            let left = String(raw.prefix(position))
            guard let tail = split(left).last, Self.englishWord(tail) else { return false }
        }
        type(" ")
        pendingSpace = atEnd
        return true
    }

    func backspace() {
        pendingSpace = false
        guard !voice else { return }
        if (undoSelection || position == 0), let last = parts.popLast() {
            raw = last.keys + raw
            position = undoSelection ? raw.count : last.keys.count
            undoSelection = !parts.isEmpty
        } else if position > 0 {
            if position == raw.utf8.count {
                // position is measured in Characters. Equality implies
                // an ASCII composition with the caret at the end.
                raw.removeLast()
            } else {
                raw.remove(at:raw.index(raw.startIndex,offsetBy:position-1))
            }
            position-=1
        } else { return }
        if raw.isEmpty, let last = parts.popLast() {
            raw = last.keys
            position = raw.count
        }
        refresh()
    }

    func move(_ delta: Int) {
        pendingSpace = false
        guard !voice else { return }
        undoSelection = false
        let end=raw.count
        position = max(0, min(end, position + delta))
        if editedInside && position==end {
            editedInside=false
            if highlight==0 && !choosingWords && !expanded && suggested.isEmpty && parts.isEmpty {
                refresh()
            }
        }
    }

    func navigate(_ delta: Int) {
        pendingSpace = false
        highlight = max(0, min(choices.count - 1, highlight + delta))
    }

    func turn(_ delta: Int) {
        pendingSpace = false
        let start = pageStart + delta * pageSize
        if choices.indices.contains(start) { highlight = start }
    }

    /// A partial selection remains reversible until the entire phrase is committed.
    func choose(_ index: Int? = nil) -> String? {
        let local = index ?? selected
        guard (0..<pageSize).contains(local), choices.indices.contains(pageStart + local) else { return nil }
        let candidate = choices[pageStart + local]
        let count = position==raw.utf8.count ? position : raw.count
        guard candidate.consumed > 0, candidate.consumed <= count else { return nil }
        if candidate.consumed < count {
            pendingSpace = false
            parts.append((String(raw.prefix(candidate.consumed)), candidate.text))
            raw.removeFirst(candidate.consumed)
            position = raw.count
            undoSelection = true
            refresh()
            return nil
        }
        if allowLearning && !voice && parts.isEmpty && (local != 0 || pageStart != 0) && candidate.text == raw && raw.utf8.count<=48 {
            let h=raw.hashValue
            if !literalVotes.contains(h) {if literalVotes.count>=16 {literalVotes.removeFirst()};literalVotes.append(h)}
        }
        var final = parts.isEmpty ? candidate.text : Self.join(prefix, candidate.text)
        if pendingSpace && final.last == " " { final.removeLast() }
        // A passive Space on our default is not a vote for our own guess.
        if allowLearning, !voice, parts.isEmpty, !choosingWords, !repairs.isEmpty,
           let history=typoHistory, history.enabled, let top=choices.first,
           (index != nil || candidate.text != top.text || suggested.contains(candidate.text)),
           let reading=PinyinForecast.spelling(candidate.text[...]) {
            if repairs.contains(where:{$0.text==candidate.text}) {
                history.feedback(typed:raw,intended:reading,accepted:true)
            } else if reading==raw,top.text != candidate.text,repairs.contains(where:{$0.text==top.text}),
                      let rejected=PinyinForecast.spelling(top.text[...]) {
                history.feedback(typed:raw,intended:rejected,accepted:false)
            }
        }
        let manual = !parts.isEmpty || choices.first?.text != candidate.text
        // A context-specific correction is not a permanent alias for the
        // mistaken spelling in a different sentence.
        if !voice && allowLearning && !suggested.contains(candidate.text) && manual &&
            !repairs.contains(where:{$0.text==candidate.text}) &&
            !repairs.contains(where:{$0.text==choices.first?.text}) {
            let keys = parts.map(\.keys).joined() + raw
            // Keep a bounded, process-local preference for selected short conversions.
            if keys.count <= 48, final.count <= 32, final != keys,
               keys.utf8.allSatisfy({ (97...122).contains($0) || $0 == 39 }) {
                recent.removeAll { $0.keys == keys }
                recent.insert((keys, final), at: 0)
                if recent.count > 96 { recent.removeLast() }
                if let lexicon, lexicon.isEnabled, final.count <= 6,
                   aliases[keys] == nil, engine.isWord(final,for:keys) {
                    lexicon.learn(keys:keys,text:final)
                }
            }
        }
        cancel()
        return final
    }

    func literal() -> String {
        let text = prefix + raw
        cancel()
        return text
    }

    func cancel() {
        editedInside=false
        literalOverlay=false
        unadapted=nil
        repairs.removeAll(keepingCapacity:true)
        contextualWord=false
        savedCandidates=nil
        expanded=false
        prefixCache.reset()
        latinCache.reset()
        leadingSpan=nil
        pendingSpace = false
        englishEnd = false
        suggested.removeAll()
        raw = ""
        parts = []
        choices = []
        position = 0
        highlight = 0
        undoSelection = false
        voice = false
    }

    func setTranscript(_ text: String) {
        cancel()
        guard !text.isEmpty else { return }
        voice = true
        raw = text
        choices = [PinyinCandidate(text: text, consumed: text.count)]
    }

    // Ranking may have inserted a protected local answer or the original draft.
    // Only mark model results that actually made it into the current list.
    func addSuggestions(_ texts: [String], fromGPT: [String]? = nil, verifiedWhole:String?=nil) {
        guard !isEmpty,!choosingWords,!expanded else { return }
        var seen = Set<String>()
        // Protect partial selections. Only an independently verified full
        // correction of a final consonant may coincide with a shorter word.
        let length = raw.count
        let partial = Set(choices.filter { $0.consumed < length }.map(\.text))
        var extra = [PinyinCandidate]()
        for text in texts where !text.isEmpty {
            if partial.contains(text) {
                guard text==verifiedWhole,text==texts.first,let c=raw.last,"ng".contains(c),
                      PinyinForecast.spelling(text[...])==String(raw.dropLast()),
                      choices.contains(where:{$0.text==text && $0.consumed==length-1}) else{continue}
            }
            extra.append(PinyinCandidate(text:text, consumed:length))
            if (!voice || text != raw) && (fromGPT?.contains(text) ?? true) {
                suggested.insert(text)
            } else {
                suggested.remove(text)
            }
        }
        choices = (extra + choices).filter { seen.insert($0.text).inserted }
        if !voice {offerPrefix()}
        highlight = 0
    }

    func resolveEnglishEnd() {englishEnd=false}

    // Combine a fresh complete reply with in-memory evidence. Preserve
    // personal/explicit choices and anchors; never request extra context.
    func fuseVerified(_ model:[String],local:[String],context:String)->[String] {
        guard let best=model.first, let first=local.first, best != first,
              mayConvertWhole,!voice,!hasPersonalChoice,!contextualWord,unadapted==nil,
              raw.utf8.count<=24,raw.utf8.allSatisfy({(97...122).contains($0)}),
              best.utf8.allSatisfy({$0>=128}),first.utf8.allSatisfy({$0>=128}) else{return model}
        let exact=PinyinForecast.spelling(first[...])==raw
        let a=exact ? SentenceDecoder.terminal(raw,matching:first).matched : 0
        let modelReading=PinyinForecast.spelling(best[...])
        var hold=exact && a>=55 && modelReading != raw &&
            !PinyinForecast.matchesAbbreviation(raw,best) && !repairs.contains(where:{$0.text==best})
        if !context.isEmpty,exact,modelReading==raw,
           PinyinRanking.preservesMeaning(first,best), !local.contains(best) {
            let left=SentenceDecoder.boundary(localHistory)
            let strength=SentenceDecoder.connection(first,after:left)
            hold = strength>=90 && strength-SentenceDecoder.connection(best,after:left)>=70
        }
        if !hold {return model}
        return [first]+model.filter{$0 != first}
    }

    func resetLearning() {
        literalVotes.removeAll()
        recent.removeAll()
        if !voice && !isEmpty { refresh() }
    }

    // Put a real prefix in slot 2 before long sentence variants. Never
    // manufacture the suffix, and never replace the best complete reading.
    private func offerPrefix() {
        guard choices.count>2,choices[0].consumed==raw.utf8.count,
              choices[0].text.utf8.count>=9,choices[1].consumed==choices[0].consumed,
              !choices[0].text.utf8.contains(where:{$0<128}) else{return}
        let lead=choices[0]
        var head:Int?,single:Int?
        for i in 1..<choices.count {
            let item=choices[i]
            guard item.consumed<lead.consumed else{continue}
            if item.text.utf8.count==3 {
                if single==nil {single=i}
                if lead.text.hasPrefix(item.text) {single=i;break}
            } else if head==nil && lead.text.hasPrefix(item.text) {head=i}
        }
        if let index=head ?? single, index>1 {
            let part=choices.remove(at:index)
            choices.insert(part,at:1)
        }
        if let index=single, let head, index>2 && index>head {
            let part=choices.remove(at:index)
            choices.insert(part,at:2)
        }
    }

    private func refresh() {
        editedInside = position != raw.utf8.count && position != raw.count
        literalOverlay=false
        unadapted=nil
        repairs.removeAll(keepingCapacity:true)
        contextualWord=false
        expanded=false
        savedCandidates=nil
        suggested.removeAll()
        highlight = 0
        choices = []
        englishEnd = false
        guard !raw.isEmpty else { prefixCache.reset(); latinCache.reset();leadingSpan=nil;return }
        var seen = Set<String>()
        // All keyboard letters, digits, apostrophes and preserved word
        // boundaries have a one-byte representation. Keep Unicode fallback.
        let n = position==raw.utf8.count ? position:raw.count
        func add(_ text: String, _ consumed: Int) {
            guard consumed > 0, consumed <= n, !text.isEmpty, seen.insert(text).inserted else { return }
            choices.append(PinyinCandidate(text: text, consumed: consumed))
        }
        if !aliases.isEmpty, let exact = aliases[raw] ?? aliases[raw.lowercased()] { add(exact, n) }
        if allowLearning {
            if let learned = recent.first(where: { $0.keys == raw }) { add(learned.text, n) }
            if let personal = lexicon?.preferred(for:raw) { add(personal,n) }
        }
        let explicit = !choices.isEmpty
        let personalOverride = hasPersonalChoice

        // Bound work for long unbroken input. The engine leaves later keys for the next step.
        let chunk = n <= 96 ? raw : String(raw.prefix(96))
        let segments = split(chunk)
        if let tail = segments.last, !explicit && n<=96 {
            englishEnd = Self.englishWord(tail)
        }
        let hasLatin = segments.count > 1 || segments.first?.literal != nil
        var mixed = hasLatin
        var latinAlternative:String?
        var nearby=committed
        if !parts.isEmpty {nearby.record(prefix)}
        if mixed && !explicit && parts.isEmpty && position==n && (6...96).contains(n) &&
            !personalOverride && ambiguousLatin(segments,chunk:chunk,context:nearby) {
            mixed=false
            englishEnd=false
        }
        if !hasLatin {leadingSpan=nil}
        if hasLatin {
            // Convert each span once. A runner-up for one isolated syllable
            // is not evidence for a second translation of the whole utterance.
            var converted = [String]()
            var headCandidates = [PinyinCandidate]()
            for (index,segment) in segments.enumerated() {
                if let literal = segment.literal {
                    converted.append(literal)
                    continue
                }
                let candidates:[PinyinCandidate]
                if index==0,let memo=leadingSpan,memo.0==segment.keys {candidates=memo.1}
                else {
                    candidates=engine.candidates(for:segment.keys,limit:16)
                    if index==0 {leadingSpan=(segment.keys,candidates)}
                }
                if index == 0 { headCandidates = candidates }
                let keyCount=segment.keys.count
                let full = candidates.compactMap { $0.consumed == keyCount ? $0.text : nil }
                let personal = allowLearning ? (recent.first { $0.keys == segment.keys }?.text
                    ?? lexicon?.preferred(for:segment.keys)) : nil
                let previous = index > 0 ? segments[index-1].literal : parts.last?.text
                let following = index+1 < segments.count ? segments[index+1].literal : nil
                let preferred = MixedTerms.rank(full, after:previous, before:following)
                // After an English tool name, prefer an attested two-character
                // word over a bare pair of independently frequent characters.
                let lexical: String?
                if let previous, previous.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }),
                   full.first?.count == 2, preferred == nil {
                    lexical = full.first { $0.count == 2 && engine.isWord($0,for:segment.keys) }
                } else { lexical = nil }
                converted.append(aliases[segment.keys] ?? personal ?? preferred ?? lexical ?? full.first ?? segment.keys)
            }
            let combined=converted.reduce("",Self.join)
            if mixed {add(combined,chunk.count)}
            else {latinAlternative=combined}
            if mixed, segments.count > 1, let head = segments.first {
                // Choosing this prefix must leave every unselected character editable.
                add(converted[0],head.keys.count)
                for part in headCandidates where part.consumed < head.keys.count
                        && converted[0].hasPrefix(part.text) {
                    add(part.text,part.consumed)
                }
                // A genuine whole-word homophone can still be picked on its own.
                for part in headCandidates where part.consumed == head.keys.count
                        && part.text.count >= 2 && !seen.contains(part.text)
                        && engine.isWord(part.text,for:head.keys) {
                    add(part.text,part.consumed)
                }
            }
        }
        if !shortcuts.isEmpty, let short = shortcut(in: chunk.lowercased()[...]), short.key.count < chunk.count {
            add(short.text, short.key.count)
        }
        // Short lower-case terms can coincide with ordinary pinyin (data = da ta).
        // A long Latin term is already a boundary. Sending the whole input to
        // typo correction would invent Hanzi for it and fill the page with noise.
        let edge=nearby.isEmpty || mixed ? 0:SentenceDecoder.boundary(nearby.tail)
        let inspect = !mixed && !explicit && !englishEnd && position==n && parts.isEmpty
            && (4...96).contains(n) && raw.utf8.allSatisfy({(97...122).contains($0)}) && !personalOverride
        // inspect proves that raw is normalized a...z and chunk == raw.
        let spelling = inspect ? Array(raw.utf8) : nil
        if let spelling, repairs.isEmpty {
            repairs=prefixCache.decoder.repairs(spelling,previous:edge,topics:nearby.topics,fields:nearby.fields,
                                               history:allowLearning ? typoHistory:nil)
        }
        if !mixed || (!chunk.contains(where: { $0.isUppercase }) &&
                      !segments.contains(where: { $0.literal != nil && $0.keys.count >= 5 })) {
            let ranked = engine.candidates(for: chunk, limit: 50, cache:prefixCache,previous:edge,topics:mixed ? 0:nearby.topics,hasRepairs:repairs.first.map{$0.text.utf16.count>=2} ?? false,validated:spelling)
            // The engine already returns unique texts. Only a preceding source
            // such as a personal alias or mixed-language span requires merging.
            if choices.isEmpty {
                #if OFFLINE_CHECKS
                precondition(Set(ranked.map(\.text)).count == ranked.count)
                precondition(ranked.allSatisfy { !$0.text.isEmpty && $0.consumed > 0 && $0.consumed <= n })
                #endif
                choices = ranked
            } else {
                for candidate in ranked {add(candidate.text,candidate.consumed)}
            }
        }
        if choices.isEmpty { add(chunk, chunk.count) }
        if !mixed && !explicit && n<=96 {
            // A phrase that was just used and is already corroborated by
            // the short-word decoder must not lose to a weaker topical cue.
            let priorTerm = committed.isEmpty || position != n || !parts.isEmpty ? nil : committed.relatedTerm(raw)
            let preferred=nearby.preferred(raw:raw,choices:choices,includeFirst:true)
            contextualWord=preferred != nil
            if !nearby.isEmpty,let better=preferred ??
                SentenceDecoder.preferShort(edge,raw:raw,choices:choices) ??
                (priorTerm==nil && !personalOverride && !style.literalCue && !style.technical ?
                  SentenceDecoder.joinedWord(nearby.tail,raw,choices) : nil) ??
                (priorTerm==choices.first?.text ? nil : SentenceDecoder.contextualChoice(nearby,raw:raw,choices:choices)),better>0 {
                let reading=choices.remove(at:better)
                choices.insert(reading,at:0)
            }
            if allowLearning, let model=corrections, model.enabled, parts.isEmpty,
               (n>=10 || !nearby.isEmpty), position==n,let first=choices.first,first.consumed==n,
               let corrected=model.suggestion(raw:raw,local:first.text,preceding:nearby.tail),
               !personalOverride,!choices.contains(where:{$0.text==corrected && $0.consumed<n}) {
                unadapted=first.text
                choices.removeAll { $0.text==corrected }
                choices.insert(PinyinCandidate(text:corrected,consumed:n),at:0)
            }
            offerPrefix()
            if let term=priorTerm, !personalOverride,
               !choices.prefix(5).contains(where:{$0.text==term}),
               !choices.contains(where:{$0.text==term && $0.consumed<n}) {
                choices.removeAll{$0.text==term}
                choices.insert(PinyinCandidate(text:term,consumed:n),at:min(3,choices.count))
            }
        }
        // Reuse a deliberate multi-character preference in a longer phrase.
        // Keep a competing whole dictionary word (e.g. 现在) in its original spot.
        if !mixed, !explicit, allowLearning, n <= 48,
           let preferred = learnedStart(),
           let first = choices.first {
            let rest = String(raw.dropFirst(preferred.keys.count))
            if rest.count >= 2, let tail = engine.candidates(for:rest,limit:6).first,
               tail.consumed == rest.count {
                let text = Self.join(preferred.text,tail.text)
                if first.text != text && !choices.contains(where:{$0.text == text && $0.consumed < n}) {
                    let retain = preferred.keys.count < 4 || engine.isWord(first.text,for:raw)
                    choices.removeAll { $0.text == text }
                    choices.insert(PinyinCandidate(text:text,consumed:n),at:retain ? 1 : 0)
                }
            }
        }
        if !repairs.isEmpty && unadapted==nil {rankRepairs(nearby,edge:edge)}
        if !mixed && !explicit && !englishEnd && position==n && parts.isEmpty &&
           n<=20 && !style.literalCue && !style.technical && !style.codeApp &&
           unadapted==nil && !contextualWord && !personalOverride && !PinyinEngine.pinned(raw) {
            let leadingRepair=repairs.first.map{$0.text==choices.first?.text &&
                ($0.priorMatch || $0.boost>0 || $0.context>=80 || $0.edit.kind == .swap)} ?? false
            QuickChoice.merge(raw,n,engine,&choices,leadingRepair)
        }
        if let alternate=latinAlternative,!choices.contains(where:{$0.text==alternate}) {
            // An accidental English boundary must not displace a selectable
            // Chinese prefix. Keep the literal interpretation available later.
            choices.insert(PinyinCandidate(text:alternate,consumed:n),at:min(pageSize,choices.count))
        }
        if !explicit && position==n && parts.isEmpty && (2...96).contains(n), let top=choices.first {
            let vote=allowLearning && !literalVotes.isEmpty && literalVotes.contains(raw.hashValue)
            if (vote || (style.literalCue && (n<=12 || top.text==raw || top.consumed<n)) || (style.technical && !style.chineseCue && top.text==raw)) &&
                raw.utf8.allSatisfy({(97...122).contains($0)}) && !personalOverride {
                if top.text != raw {
                    choices.removeAll{$0.text==raw}
                    // Never let a preceding Latin token alone lock the next word
                    // to Latin. Keep the other reading next to the best candidate.
                    // Preserve the network veto even when the Han reading wins.
                    let preferHan = !vote && !style.requestedLiteral &&
                        acceptsChineseAfterLatin(top, length:n)
                    choices.insert(PinyinCandidate(text:raw,consumed:n),at:preferHan ? 1 : 0)
                    literalOverlay=true
                }
                englishEnd=false
            } else if !mixed && !englishEnd && (n>=3 || (n==2 && top.consumed==n && top.text.utf16.count==2 && !style.latinToken)),unadapted==nil,!contextualWord {
                let open = top.consumed<n || (top.text.utf8.count==n && top.text==raw)
                // Full spellings, user choices and the original meaning of a
                // Latin run are hard constraints. An attested typo competes
                // with a compressed reading even if both consume every key.
                guard open || (n<=24 && !prefixCache.completeReading &&
                      !style.technical && !style.codeApp && !style.literalCue &&
                      repairs.first?.hasLiteral != true &&
                      !(repairs.first?.edit.kind == .extra && top.text.hasSuffix("儿")) &&
                      !PinyinEngine.pinned(raw) &&
                      top.text.utf8.allSatisfy({$0>=128})),
                      !personalOverride,raw.utf8.allSatisfy({(97...122).contains($0)}) else{return}
                if !open,let repair=repairs.first,repair.text==top.text {
                    // A doubled key is strong evidence of a real slip. With
                    // a distinct extra key, test whether it is an initial.
                    guard repair.edit.kind == .extra, !repair.priorMatch,repair.boost==0,
                          !adjacentRepeat(repair.edit),n>=4 else{return}
                }
                if !committed.isEmpty && !style.codeApp && !style.technical && !style.literalCue &&
                    !prefixCache.completeReading && repairs.isEmpty && n<=4 && !PinyinEngine.pinned(raw),
                   let last=committed.recentInitials(raw), !EnglishSpacing.isSingleWord(raw) {
                    if let at=choices.firstIndex(where:{$0.text==last}) {
                        if choices[at].consumed==n {choices.swapAt(0,at)}
                    } else {choices.insert(PinyinCandidate(text:last,consumed:n),at:0)}
                    contextualWord=true
                    literalOverlay = top.text != choices.first?.text
                    return
                }
                nova.merge(raw,n,edge,&choices,style,competing:!open,repair:repairs.first)
                literalOverlay = top.text != choices.first?.text
            }
        }
    }

    private func acceptsChineseAfterLatin(_ first:PinyinCandidate, length n:Int)->Bool {
        guard first.consumed == n,
              first.text.unicodeScalars.allSatisfy({ (0x3400...0x9fff).contains($0.value) })
        else { return false }
        let length = first.text.utf16.count
        if style.afterMember {
            if style.identifierMember {return false}
            // A dot suggests an identifier. Give an unambiguous Chinese word
            // a route back to first place without authorizing an online call.
            // Single-syllable homographs and short code identifiers keep Latin.
            guard length>=2 else{return false}
            if engine.isFullPinyin(Array(raw.utf8)) {
                if style.structuredMember && EnglishSpacing.isSingleWord(raw) {return false}
                if n>=4 && length<=4 && engine.isWord(first.text,for:raw) {return true}
                return n>=6 && Nova.shape(raw)<0 && !EnglishSpacing.isSingleWord(raw)
            }
            guard n>=2, n<=10, length==n, !style.structuredMember || n>=4,
                  !raw.utf8.contains(where:{$0==97 || $0==101 || $0==105 || $0==111 || $0==117 || $0==118}),
                  !EnglishSpacing.isSingleWord(raw) else{return false}
            return PinyinEngine.conversational(raw,first.text)
        }
        if style.latinToken && !style.codeApp && engine.isFullPinyin(Array(raw.utf8)) {
            // A product name offers weak evidence. Restore an attested reading
            // before falling back to English word-shape estimates. When the
            // exact same keys have two valid readings, keep both on page one.
            if length == 1 { return true }
            if length <= 4 && engine.isWord(first.text,for:raw) {return true}
            return !EnglishSpacing.isSingleWord(raw) && Nova.shape(raw) < 8
        }
        guard length >= 2 else { return false }
        if n>=4 && engine.isFullPinyin(Array(raw.utf8)) {
            return !EnglishSpacing.isSingleWord(raw) && Nova.shape(raw) < 8
        }
        return style.latinToken && length == n &&
            !raw.utf8.contains(where:{ $0==97 || $0==101 || $0==105 || $0==111 || $0==117 || $0==118 })
    }

    // A lowercase dictionary hit inside a continuous string is a hypothesis,
    // not a hard separator. Check the two pinyin edges it would leave and
    // compete against a complete reading or a single well-supported repair.
    // Case, typed spaces, aliases, whole terms and known phrases stay intact.
    private func ambiguousLatin(_ segments:[Segment],chunk:String,context:CommitContext)->Bool {
        guard let i=segments.firstIndex(where:{$0.literal != nil}),let text=segments[i].literal,
              (3...15).contains(segments[i].keys.utf8.count),
              chunk.utf8.allSatisfy({(97...122).contains($0)}),
              !segments.dropFirst(i+1).contains(where:{$0.literal != nil}) else{return false}
        let token=segments[i].keys
        let phrase=text.contains(" ")
        guard let initial=token.first else{return false}
        let known=Self.terms[initial]?.contains(where:{$0.key==token}) == true
        if known && (phrase || token.utf8.count>=5) {return false}
        if segments.count==1 && (!phrase || known) {return false}
        if phrase && text.split(separator:" ").contains(where:{$0.utf8.count>=5}) {return false}
        let broken=segments.contains{$0.literal==nil && !engine.isFullPinyin(Array($0.keys.utf8))}
        let doubled=token.utf8.first==token.utf8.dropFirst().first
        let letters=Array(chunk.utf8)
        if broken && engine.isFullPinyin(letters) {return true}
        if !broken && !doubled && known {return false}
        let possible=prefixCache.decoder.repairs(letters,previous:SentenceDecoder.boundary(context.tail),
                topics:context.topics,fields:context.fields,history:allowLearning ? typoHistory:nil)
        guard let first=possible.first,first.text.utf16.count>=2 else{return false}
        let repeated=first.edit.kind == .extra && adjacentRepeat(first.edit)
        let adjacent=first.context>=80 || first.advantage>=145
        if broken && (adjacent || first.edit.kind == .swap || repeated) ||
           doubled && repeated && (adjacent || first.text.utf16.count==2) ||
           !known && phrase && (first.edit.kind == .swap || repeated || first.context>=80) ||
           !known && first.edit.kind == .swap && first.context>=80 ||
           first.edit.kind == .swap && first.advantage>=165 && first.context>=80 {
            repairs=possible
            return true
        }
        return false
    }

    private func rankRepairs(_ ctx:CommitContext,edge:UInt64) {
        let n=raw.utf8.count
        guard let top=repairs.first,let current=choices.first else{return}
        let legal=top.hasLiteral || engine.isFullPinyin(Array(raw.utf8))
        let length=current.text.utf16.count
        let complete=current.consumed==n
        let original=complete ? current.text : ""
        // External evidence must distinguish the two actual candidates. A
        // nonempty context, in isolation, never lowers the cost of an edit.
        let join=SentenceDecoder.connection(original,after:edge)
        let external=SentenceDecoder.connection(top.text,after:edge)
        let differential=external-join
        let exactWord=complete && n<=16 && length<=4 && !legal && engine.isWord(original,for:raw)
        let replace:Bool
        if legal && complete {
            let compressed=length>top.text.utf16.count
            let fragment=compressed && original.contains(where:{"呣嗯额哦噢诶咯".contains($0)})
            let margin=top.advantage
            let contextual=top.priorMatch && margin>12 && SemanticFields.context(original) & ctx.fields==0 &&
                (length<=4 || SentenceDecoder.cohesion(top.text,after:edge)>=SentenceDecoder.cohesion(original,after:edge))
            let collocation=external>=80 && differential>=58 && margin>=40
            let recovery=fragment && (margin>82 || !top.hasLiteral) ||
                compressed && margin>215 && top.edit.kind == .extra && adjacentRepeat(top.edit)
            let related=top.context>=120 && margin>130 &&
                SemanticFields.context(top.text) & ~SemanticFields.context(original) != 0
            let common=top.boost>=16 && margin>66
            let internalCue=((related || common) &&
                SentenceDecoder.cohesion(top.text,after:edge) > SentenceDecoder.cohesion(original,after:edge)+52)
                || ((margin>=145 || top.edit.kind == .omit && margin>=95) && top.context>=59 &&
                    SentenceDecoder.bridgesGap(original,top.text,left:edge))
            // The highest-scoring literal may cut a word in the middle.
            // Compare a repair against other complete literal paths too,
            // requiring the same sound up to a single character at the gap.
            let alternateBridge = top.edit.kind == .omit && margin>=70 && top.context>=90 &&
                length>=5 && length==top.text.utf16.count &&
                choices.prefix(6).contains { other in
                    other.consumed==n && other.text != original &&
                    SentenceDecoder.bridgesGap(other.text,top.text,left:edge)
                }
            let established=internalCue && length<=4 && engine.isWord(original,for:raw)
            // A dropped key or a transposition can leave a perfectly legal
            // spelling split into unrelated syllables. Require both a large
            // lattice margin and independent evidence in the rendered text.
            // Keep an attested word, a user choice and explicit negation safe.
            let resegmented:Bool
            switch top.edit.kind {
            case .omit:
                // A sentence-final particle stranded in the middle is weak
                // evidence for an exact spelling. Demand a supported join at
                // the repair itself, not simply a more common whole sentence.
                let stranded = margin>=100 && top.context>=90 && length>=3 &&
                    length==top.text.utf16.count &&
                    zip(original.dropLast(),top.text).contains { a,b in
                        a != b && "么嘛吗呢吧啦呣嗯诶".contains(a)
                    }
                resegmented = (margin>=155 && length>=top.text.utf16.count) || stranded
            case .swap: resegmented = margin>=132
            case .extra: resegmented = compressed && margin>=140 &&
                    (top.context>=80 || adjacentRepeat(top.edit))
            default: resegmented = false
            }
            let supported = resegmented && abs(length-top.text.utf16.count)<=1 &&
                !contextualWord && !(length<=4 && engine.isWord(original,for:raw)) &&
                SentenceDecoder.cohesion(top.text,after:edge)>=SentenceDecoder.cohesion(original,after:edge)+32 &&
                original.filter(\.isNumber)==top.text.filter(\.isNumber)
            replace = !contextualWord && (contextual || collocation || recovery || supported || alternateBridge || (internalCue && !established)) &&
                top.text.utf16.count>=2 && (top.text.utf16.count==length || recovery || supported) &&
                Self.preservesMeaning(original,top.text)
        } else {
            let short = n<6 && !legal && !exactWord && top.text.utf16.count==2 &&
                (!complete || original==raw || length>2) &&
                (top.edit.kind == .omit || top.edit.kind == .swap) &&
                SentenceDecoder.cohesion(top.text,after:edge)>=SentenceDecoder.cohesion(original,after:edge)+33
            replace=(n>=6 || short) && top.text.utf16.count>=2 && !exactWord
        }
        // Retain literal and partial choices with their original consumption.
        // A corrected word can consume the entire buffer only if it does not
        // collide with a visible prefix choice.
        for (j,item) in repairs.prefix(2).enumerated().reversed() {
            if item.text==current.text || item.text.utf16.count<2 {continue}
            if legal && !replace && item.hasLiteral && item.advantage < -35 && item.context<72 {continue}
            let credible = j==0 && ctx.isEmpty && item.advantage>=100 && item.context>=59 &&
                (item.edit.kind == .omit || item.edit.kind == .swap)
            let prominent = !legal || (j==0 && replace) || credible || item.priorMatch ||
                (j==0 && external>=70 && differential>=35) || item.boost>=12
            var slot=j==0 && replace ? 0 : min(choices.count,prominent ? 3 : 5)
            let existing=choices.firstIndex(where:{$0.text==item.text})
            guard existing.map({$0>slot && choices[$0].consumed==n}) ?? true else{continue}
            if let existing {choices.remove(at:existing)}
            // Keep one useful prefix on page one. When there are two, lend
            // the second slot to a plausible repair without evicting any
            // complete readings. The second prefix remains on page two.
            if slot==5 && j==0 && item.advantage>=34 {
                var partial:Int?
                for i in 1..<5 where choices[i].consumed<n {
                    if partial != nil {
                        let word=choices.remove(at:i)
                        choices.insert(word,at:4)
                        slot=4
                        break
                    }
                    partial=i
                }
            }
            choices.insert(PinyinCandidate(text:item.text,consumed:n),at:slot)
        }
    }

    private func adjacentRepeat(_ edit:Slip)->Bool {
        var last:UInt8=0
        for key in raw.utf8 {
            if key==last && key==edit.typed {return true}
            last=key
        }
        return false
    }

    private static func preservesMeaning(_ a:String,_ b:String)->Bool {
        let fragile="不没无勿别未非否"
        return a.filter(fragile.contains)==b.filter(fragile.contains)
    }

    // Full model replies can support a competing reading even if the literal
    // spelling is legal. Prefix guesses, personal terms and mixed text never
    // relax the automatic ranker's protection.
    func corroborates(_ text:String?,withPrevious:Bool)->Bool {
        guard let text,mayConvertWhole,!hasPersonalChoice,unadapted==nil,!contextualWord,
              let current=choices.first?.text,text != current,
              raw.utf8.allSatisfy({(97...122).contains($0)}),
              current.utf8.allSatisfy({$0>=128}),PinyinRanking.ordinaryNegatives(current)==PinyinRanking.ordinaryNegatives(text),
              let sound=PinyinForecast.spelling(text[...]) else{return false}
        // The local beam prices nearby keys aggressively. A full model call
        // may attest a more distant replacement (including a vowel confusion),
        // but it still has to explain every character with at most one edit.
        let slip=TypoHistory.slip(typed:raw,intended:sound)
        if withPrevious && !priorText.isEmpty && (2...4).contains(text.utf16.count) {
            if sound==raw {return true}
            guard slip != nil else{return false}
            return engine.isWord(text,for:sound) || repairs.contains{$0.text==text}
        }
        guard text.utf16.count>=3,let slip else{return false}
        if repairs.contains(where:{$0.text==text}) {return true}
        if current.utf16.count==text.utf16.count,
           let local=PinyinForecast.spelling(current[...]),local==raw,
           zip(current,text).filter({$0 != $1}).count<=2 {return true}
        return slip.kind != .extra &&
            SentenceDecoder.cohesion(text,after:0)>SentenceDecoder.cohesion(current,after:0)+65
    }

    private func learnedStart() -> (keys:String,text:String)? {
        var best = lexicon?.prefix(for:raw)
        for word in recent where word.keys.count < raw.count && word.keys.count > (best?.keys.count ?? 0)
           && (2...6).contains(word.text.count) && raw.hasPrefix(word.keys) {
            best = word
        }
        return best
    }

    private static func join(_ left: String, _ right: String) -> String {
        guard let a = left.last, let b = right.first else { return left + right }
        func han(_ ch: Character) -> Bool {
            guard let u = ch.unicodeScalars.first?.value else { return false }
            return (0x3400...0x9fff).contains(u) || (0x20000...0x323af).contains(u)
        }
        func latin(_ ch: Character) -> Bool { ch.isASCII && (ch.isLetter || ch.isNumber) }
        return left + ((han(a) && latin(b)) || (latin(a) && han(b)) ? " " : "") + right
    }

    private typealias Token = (key: String, text: String)
    private var shortcuts: [Character: [Token]] = [:]
    private static func index(_ words: [String: String]) -> [Character: [Token]] {
        var table = [Character: [Token]]()
        for (key, word) in words where !word.isEmpty {
            let lower = key.lowercased()
            if let first = lower.first { table[first, default: []].append((lower, word)) }
        }
        for key in table.keys { table[key]!.sort { $0.key.count > $1.key.count } }
        return table
    }

    private func shortcut(in tail: Substring) -> Token? {
        guard let first = tail.first else { return nil }
        return shortcuts[first]?.first(where: { tail.hasPrefix($0.key) })
    }

    // Common words support unspaced lowercase input. Preserve explicitly typed casing.
    // A custom alias can supply additional names, preferred spellings or expansions.
    private static let terms: [Character: [Token]] = {
        let words = """
        Python NumPy SciPy Jupyter pandas PyTorch TensorFlow Julia Rust Swift SwiftUI JavaScript
        TypeScript Java Kotlin CUDA MATLAB Mathematica Fortran LaTeX BibTeX Overleaf Markdown
        Linux macOS iPhone iPad MacBook Apple Windows GitHub GitLab Git Docker Xcode VSCode
        ChatGPT OpenAI Codex Claude Gemini GPT API JSON HTTP HTTPS HTML SQL SSH VPN URL GPU CPU
        PDF CSV Excel Word PowerPoint Zoom Slack Gmail Chrome Safari Google DeepSeek WiFi
        QCD QED QFT EFT SCET NLO NNLO NNLL DGLAP TMD SMEFT QGRAF Feynman FeynCalc FeynRules
        MadGraph MonteCarlo Collider LHC CERN ROOT FastJet Pythia Wolfram TeX
        arXiv INSPIRE Higgs Dirac Lorentz Wilson Fourier Hamiltonian Lagrangian GeV TeV MeV keV
        hello world thanks email meeting paper reference abstract draft deadline data model
        code review debug test file folder update download upload example server client
        terminal project function script package notebook dataset prompt token batch report
        English Chinese introduction appendix equation figure table proof theorem
        summary slides seminar workshop experiment physics result calculation integral
        cross section amplitude factorization coupling loop diagram matrix element expansion
        error message commit pull request merge branch build install release version
        online offline text audio input output sample benchmark interface settings window
        conference schedule calendar office backup network login account screenshot browser computer
        use vision tool method user source command line machine learning deep calling
        development software hardware keyboard mouse advanced algorithms testing remote local
        main master screen desktop laptop microphone video files security performance
        optimization system product experience service support minutes weekly daily next last
        first second today tomorrow feedback business important simple complex solution problem
        solving management team short term human interaction translation recognition speech
        language academic writing summer school particle international internet things editor
        chat bot transformer generative diffusion bakery coffee morning night weather london
        paris city york francisco animal music games green light water mountain river ocean
        breeze big dog cat box car bus job new app log web site red tea dry hot air textbook
        homework website background frontend backend codebase username password workflow
        smartphone headphone natural processing neural large small training inference reasoning
        artificial intelligence science database search engine context assistant agent visual
        studio design developer documentation research proposal quantum field theory gravity
        mechanics high energy condensed matter standard black hole dark string general
        relativity path phase space group gauge symmetry tensor transformation renormalization
        linear algebra differential equations statistics signal probability distribution mixed
        mode voice real time open page application mobile public private cloud computing access
        key secret environment variable control change good afternoon evening happy birthday
        year thank very much best regards welcome work flow notes todo list task plan blue
        yellow orange banana quick brown fox jumps over lazy analysis mining fitting regression
        tools manager image generation editing photo library networks object detection models
        vector connection status health check memory usage attention mechanism protocol coding
        """
        var dictionary = [String: String]()
        for word in words.split(whereSeparator: \.isWhitespace) { dictionary[word.lowercased()] = String(word) }
        // Prefer complete phrases over ambiguous prefixes. These are also
        // the places where a short connector is safe (e.g. "of" or "to").
        for phrase in ["computer use", "computer vision", "tool use", "input method",
                       "user interface", "source code", "open source", "command line",
                       "machine learning", "deep learning", "function calling",
                       "thank you", "how are you", "nice to meet you", "i love you",
                       "state of the art", "end to end", "text to speech", "speech to text",
                       "chain of thought", "language model", "large language model",
                       "natural language processing", "quantum field theory", "code review",
                       "hello world", "data science", "artificial intelligence", "real time",
                       "visual studio code", "big data", "user experience", "pull request",
                       "san francisco", "long term", "run code", "cross section", "matrix element",
                       "high energy physics", "unit test"] {
            // Prefixes of multi-word phrases include function words such as
            // "of" in "state of the art". Their spaces must remain editable.
            let words = phrase.split(separator:" ")
            for n in 1..<words.count {
                let part = words.prefix(n).joined(separator:" ")
                if n > 1 || (part.count >= 3 && !["long","san","run"].contains(part)) {
                    dictionary[part] = dictionary[part] ?? part
                }
            }
            for separator in ["", " ", "-", "_"] {
                let token = phrase.replacingOccurrences(of:" ",with:separator)
                dictionary[token] = separator.isEmpty ? phrase : token
            }
        }
        return index(dictionary)
    }()

    private typealias Segment = (keys: String, literal: String?)
    private static func englishWord(_ segment:Segment) -> Bool {
        guard let text = segment.literal, let end = text.last,
              end.isASCII && end.isLetter else { return false }
        return text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || " -_".contains($0)) }
    }

    // Most lower-case runs have no possible literal token. Reject those
    // with a three-byte prefix table before allocating substrings at each
    // possible boundary. A positive hit still needs the full existing check.
    // Group by the actual three-letter prefix, keeping longest first.
    // ASCII lowercase only. A rolling index is also used to reject an input
    // with no possible literal before allocating substrings.
    private static let latinStarts:[[Token]] = {
        var active=[[Token]](repeating:[],count:26*26*26)
        for group in terms.values {
            for term in group {
                var prefix=0, digits=0
                for c in term.key.utf8.prefix(3) {
                    guard (97...122).contains(c) else{break}
                    prefix=prefix*26+Int(c-97);digits+=1
                }
                if digits==3 {active[prefix].append(term)}
                else if term.key.utf8.count==digits {return []}
            }
        }
        return active
    }()
    private static func mightContainTerm(_ input:String) -> Bool {
        let table=latinStarts
        guard !table.isEmpty else{return true}
        var index=0,seen=0
        var boundaries:UInt=0
        for byte in input.utf8 {
            guard (97...122).contains(byte) else{return true}
            index=(index%676)*26+Int(byte-97)
            seen+=1
            if seen>=3 && !table[index].isEmpty && (seen==3 || (boundaries & 4) != 0) {return true}
            let last:UInt
            switch byte {
            case 97,101,105,111,117,118,110,103,114:last=1
            default:last=0
            }
            boundaries = (boundaries << 1) | last
        }
        return false
    }
    @inline(__always) private static func term(_ tail:Substring) -> Token? {
        var prefix=0, digits=0
        for x in tail.utf8.prefix(3) {
            guard (97...122).contains(x) else{break}
            prefix=prefix*26+Int(x-97);digits+=1
        }
        let list:[Token]
        if digits==3 && !latinStarts.isEmpty {list=latinStarts[prefix]}
        else if !latinStarts.isEmpty {return nil}
        else if let ch=tail.first,let fallback=terms[ch] {list=fallback}
        else {return nil}
        return list.first {tail.utf8.starts(with:$0.key.utf8)}
    }
    private func split(_ input: String) -> [Segment] {
        if shortcuts.isEmpty && input != "i" && !Self.mightContainTerm(input) {
            return EnglishSpacing.parts(input,engine:engine,cache:latinCache) ?? [(input,nil)]
        }
        guard input.utf8.allSatisfy({ $0 < 128 }) else { return [(input, input)] }
        let lower = input.lowercased()
        var segments: [Segment] = []
        var begin = input.startIndex, i = begin
        while i < input.endIndex {
            let tail = lower[i...]
            let ch = input[i]
            let boundary = i == begin || ch.isUppercase || "aeiouvngr'".contains(input[input.index(before: i)])
            let alias = shortcuts.isEmpty ? nil : shortcut(in: tail)
            let term = boundary ? Self.term(tail) : nil
            var end = input.index(after: i)
            var replacement: String?
            if let alias, alias.key.count >= 3 {
                end = input.index(i, offsetBy: alias.key.count)
                replacement = alias.text
            } else if let term {
                end = input.index(i, offsetBy: term.key.count)
                let original = String(input[i..<end])
                if original == term.key {
                    // Avoid splitting pinyin finals (e.g. taking GPU out of shangpu
                    // or API out of huaping). Explicitly capitalized terms always win.
                    let before: Character? = i == begin ? nil : input[input.index(before: i)]
                    let after = lower[end...]
                    // Do not consume part of the pinyin after an English
                    // span. "key" is an English word but ke + yi is Chinese.
                    let stealsPinyin = term.key.count <= 4 && !after.isEmpty &&
                        engine.isFullPinyin(Array(tail.prefix(while:{ $0.isLetter }).utf8)) &&
                        !engine.isFullPinyin(Array(term.key.utf8))
                    if stealsPinyin || (before == "n" && ch == "g") ||
                       ((before == "u" || before == "i") && ch == "a") ||
                       after.hasPrefix("ng") || after == "u" {
                        i = input.index(after: i)
                        continue
                    }
                    replacement = term.text
                } else {
                    replacement = original
                }
            } else if ch.isUppercase {
                // Unlisted acronyms and scientific symbols stay literal.
                while end < input.endIndex && input[end].isUppercase { end = input.index(after: end) }
                if end == input.index(after: i) {
                    while end < input.endIndex && input[end].isLowercase { end = input.index(after: end) }
                }
            } else if ch.isLowercase || ch == "'" {
                i = end
                continue
            }
            if begin < i { segments.append((String(input[begin..<i]), nil)) }
            let token = String(input[i..<end])
            segments.append((token, replacement ?? token))
            i = end
            begin = end
        }
        if begin < input.endIndex { segments.append((String(input[begin...]), nil)) }
        // Keep the key count separate from the displayed word boundaries.
        // Never insert a space inside an explicit identifier or custom alias.
        let plain = input.utf8.allSatisfy { (97...122).contains($0) }
        if plain && segments.count > 1 && !segments.contains(where:{ aliases[$0.keys] != nil }) {
            // A known word can contain a shorter word (key + board). If
            // partial matches left gaps, try a whole dictionary reading first.
            if segments.contains(where: { $0.literal == nil }),
               let reading = EnglishSpacing.parts(input,engine:engine,whole:true) {
                return reading
            }
        }
        var expanded = [Segment]()
        for segment in segments {
            if segment.literal == nil, let words = EnglishSpacing.parts(segment.keys,engine:engine,cache:latinCache) {
                expanded.append(contentsOf:words)
            } else if segment.keys == "i" && segments.count == 1 {
                expanded.append(("i","i"))
            } else { expanded.append(segment) }
        }
        var compact = [Segment]()
        for segment in expanded {
            if let last = compact.last, Self.englishWord(last), Self.englishWord(segment),
               let left = last.literal, let right = segment.literal,
               last.keys.utf8.allSatisfy({ (97...122).contains($0) || $0 == 32 }),
               segment.keys.utf8.allSatisfy({ (97...122).contains($0) }),
               aliases[last.keys] == nil, aliases[segment.keys] == nil {
                let joined = last.keys + segment.keys
                let display = EnglishSpacing.isSingleWord(joined) ? joined : left + " " + right
                compact[compact.count-1] = (joined,display)
            } else {
                compact.append(segment)
            }
        }
        return compact
    }
}

import Foundation

// Only a language hint survives a commit. The editor's existing content never enters this detector.
struct InputStyle {
    var codeApp = false
    var level = 0
    var literalCue = false
    private(set) var requestedLiteral = false
    private(set) var latinToken = false
    private(set) var afterMember = false
    private(set) var structuredMember = false
    private(set) var identifierMember = false
    var chineseCue = false
    var technical = false
    mutating func reset() {
        level=0;literalCue=false;chineseCue=false;technical=false
        requestedLiteral=false
        latinToken=false;afterMember=false;structuredMember=false;identifierMember=false
    }
    mutating func bind(_ id:String) {
        let s=id.lowercased()
        codeApp=["terminal","iterm","alacritty","wezterm","ghostty","xcode","vscode","jetbrains","texshop","texstudio","sublimetext","cursor","zedindustries"].contains{ s.contains($0) }
        reset()
    }
    private static let markers:[UInt16:[([UInt8],UInt8)]] = {
        var table=[UInt16:[([UInt8],UInt8)]]()
        for (words,flag) in [(["英文","原样","原文","原拼写","按字母","不翻译","缩写","小写","首字母","字符代码","字母代码","字段名","英文名","扩展名","后缀名","对象名","键名","属性名","快捷键","版本号","命令","变量名","库名","包名","函数名","标识符","拼写","literal","command","lowercase","identifier","abbreviation","package","acronym","command line"],UInt8(1)),(["中文","写成汉字","用汉字","转成汉字","中文意思","拼音输入","简拼输入","转成中文"],2),(["终端","库函数","代码","编译器","安装包","软件包","插件","模块","环境变量","编程","程序包","工具名","文件名","源码","路径","latex","python","import ","git ","pip ","npm "],4),(["不要转成中文"],8)] {
            for word in words {let a=Array(word.utf8);table[UInt16(a[0])<<8|UInt16(a[1]),default:[]].append((a,flag))}
        }
        return table
    }()
    private static func hints(_ text:Substring)->UInt8 {
        if text.utf8.count<4 {return 0}
        let b=Array(text.utf8)
        var result:UInt8=0
        @inline(__always) func lower(_ c:UInt8)->UInt16 { UInt16((65...90).contains(c) ? c+32:c) }
        for i in 0..<(b.count-1) {
            guard let patterns=markers[lower(b[i])<<8|lower(b[i+1])] else{continue}
            outer:for (word,bit) in patterns where i+word.count<=b.count && result & bit==0 {
                for j in 2..<word.count {
                    let d=b[i+j]
                    if ((65...90).contains(d) ? d+32:d) != word[j] {continue outer}
                }
                result |= bit
            }
        }
        return result
    }
    mutating func note(_ committed:String) {
        let span=committed.suffix(40)
        guard !span.isEmpty else{return}
        var latin=0,han=0,code=false
        for c in span.unicodeScalars {
            switch c.value {
            case 65...90,97...122:latin+=1
            case 0x3400...0x9fff:han+=1
            case 92,95,96,47,123,125,61,36:code=true
            case 10,13:reset();return
            default:break
            }
        }
        let separateDot = span=="." && latinToken
        let flags=Self.hints(span)
        chineseCue=flags & 2 != 0
        literalCue=flags & 1 != 0 && (!chineseCue || flags & 8 != 0)
        requestedLiteral=literalCue
        // A standalone technical term can be followed by a Chinese word.
        latinToken=latin>=2 && (latin==span.utf8.count ||
            (span.last==" " && latin+1==span.utf8.count))
        // English identifier after an object member separator, a filename stem, or a command.
        // Inspect the shape in place, and keep only the category until focus changes.
        afterMember=separateDot;structuredMember=separateDot && codeApp;identifierMember=false
        if separateDot {literalCue=true}
        let suffix=span.utf8.suffix(2)
        if suffix.count==2,let c=suffix.first,let end=suffix.last,
           (c>=65 && c<=90 || c>=97 && c<=122 || c==95 || c==41 || c==93),
           end==46 || end==47 || end==95 || end==58 {
            literalCue=true
            if end==46 && !requestedLiteral {
                afterMember=true
                // Limit this to the receiver token, so earlier English
                // acronyms or a path in the sentence cannot force Latin.
                var upper=false
                for b in span.utf8.dropLast().reversed() {
                    if b==95 || (upper && (97...122).contains(b)) {identifierMember=true;break}
                    if (65...90).contains(b) {upper=true;continue}
                    if !(97...122).contains(b) && !(48...57).contains(b) {break}
                    upper=false
                }
                structuredMember=codeApp || code || span.utf8.contains { (65...90).contains($0) }
            }
        }
        if latin>=2 && span.last==" " && !chineseCue {literalCue=true}
        if latin>=3 && han==0 && !chineseCue {literalCue=true}
        technical=code || flags & 4 != 0
        if latin>=2 || han>0 {
            level=max(-4,min(4,level/2+(latin>0 && han>0 ? -1 : (latin>han ? -3:2))))
        }
    }
}

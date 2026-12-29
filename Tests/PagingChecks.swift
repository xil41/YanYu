import AppKit
@MainActor func runPagingChecks() {
    let s=Session()
    var committed=[String]()
    s.onCommit={committed.append($0)}
    func key(_ text:String,_ code:UInt16=0,_ mods:NSEvent.ModifierFlags=[]) {
        let e=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,timestamp:0,
            windowNumber:0,context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)!
        precondition(s.handle(e),"Not handled \(text) \(code)")
    }
    func spell(_ raw:String) {for c in raw {key(String(c))}}
    func down(){key("\u{f701}",125)}
    func up(){key("\u{f700}",126)}
    func esc(){key("\u{1b}",53)}
    spell("kuaciyujing")
    let list=s.buffer.page
    precondition(list.prefix(3)==["跨词语境","跨词","跨"])
    down()
    precondition(s.buffer.expanded && s.buffer.grid.count==25 && s.buffer.pageNumber==0)
    down()
    precondition(s.buffer.pageNumber==1 && s.buffer.selected==0)
    up()
    precondition(list==s.buffer.page)
    key("\u{f703}",124)
    precondition(s.buffer.selected==1)
    esc()
    precondition(!s.buffer.expanded && s.buffer.raw=="kuaciyujing" && committed.isEmpty)
    key("2",19)
    precondition(committed.isEmpty && s.buffer.marked=="跨词yujing" && s.buffer.page.first=="语境")
    key("\u{7f}",51)
    precondition(s.buffer.raw=="kuaciyujing")
    key("2",19);key(" ",49)
    precondition(committed==["跨词语境"])
    s.stop()
    spell("shi");key("=",24)
    precondition(s.buffer.pageNumber==1)
    key("-",27);precondition(s.buffer.pageNumber==0)
    key("",24);precondition(s.buffer.pageNumber==1)
    key("[",33);key("]",30);precondition(s.buffer.pageNumber==1)
    key("+",24,.shift);precondition(s.buffer.expanded)
    key("\u{f72d}",121)
    precondition(s.buffer.gridStart==5 && s.buffer.pageNumber==6)
    key("\u{f72c}",116)
    precondition(s.buffer.pageNumber==1)
    let expect=s.buffer.page[2]
    key("3",20)
    precondition(committed.last==expect && s.buffer.isEmpty)
    s.stop()
    spell("kuaci");key(" ",49);spell("yujing")
    precondition(s.buffer.page.first=="语境")
    key(" ",49)
    precondition(committed.suffix(2)==["跨词","语境"])
    s.stop()
    spell("tianqi");key(" ",49);spell("yujing")
    precondition(s.buffer.page.first=="预警")
    s.stop()
    spell("kuaci");key(" ",49)
    precondition(s.buffer.hasContext)
    s.stop()
    precondition(!s.buffer.hasContext)
    spell("yujing");precondition(s.buffer.page.first=="预警")
    s.stop()
    spell("shi");key("\u{f701}",125,.option)
    precondition(s.buffer.expanded && s.buffer.choosingWords && s.buffer.numberOfPages>10)
    let value=s.buffer.grid[7]
    let slot=s.buffer.selectInGrid(7)!
    s.select(slot)
    precondition(s.buffer.isEmpty && committed.last==value)
    s.stop()
    print("Word selection, five-row paging, grid click, escape, local context and reset passed")
}

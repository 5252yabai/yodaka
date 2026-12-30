@testable import Targeting
@testable import Interaction
import AppKit
@testable import WindowAccess
import XCTest

final class HintLabelTests: XCTestCase {
    @MainActor
    private func window(with count: Int) -> (Canvas,HintScope,[Hint]) {
        let screen = CGRect(x:0,y:0,width:1200,height:800)
        let canvas = Canvas(frame:screen)
        canvas.grid = Grid(bounds:screen)
        let app = AXUIElementCreateApplication(getpid())
        let scope = HintScope(WindowScope(pid:getpid(),screen:screen,window:app))
        let buttons = (0..<count).map { i in
            Hint(element:app,frame:CGRect(x:i%30*40,y:i/30*27,width:32,height:20),title:"Item \(i)")
        }
        return (canvas,scope,buttons)
    }

    @MainActor
    func testRescanOnlyChangesLabelsNeededToRestoreSingleKeys() {
        let (canvas,scope,items) = window(with:40)
        var buttons = items
        canvas.present(buttons,in:scope)
        let keys = Dictionary(uniqueKeysWithValues:canvas.choices.map { ($0.1.identity,$0.0) })
        buttons.remove(at:30)
        canvas.present(buttons,in:scope)
        XCTAssertTrue(canvas.choices.allSatisfy { keys[$0.1.identity] == $0.0 })
        buttons.removeFirst()
        canvas.present(buttons,in:scope)
        XCTAssertEqual(canvas.choices.filter { $0.0.count == 1 }.count,28)
        XCTAssertEqual(canvas.choices.filter { keys[$0.1.identity] != $0.0 }.count,1)
    }

    @MainActor
    func testMixedLabelsFitTheirOwnBadgesWhenTargetsMove() {
        let (canvas,scope,buttons) = window(with:30)
        canvas.present(buttons,in:scope)
        canvas.reposition([buttons[29],buttons[0]],in:scope)
        let choices = canvas.choices
        XCTAssertEqual(choices.map { $0.0 },["5S","A"])
        let layout = HintLayout(choices,bounds:canvas.bounds,guideSize:.zero)
        XCTAssertEqual(layout.badges.map(\.width),[20,17])
    }

    @MainActor
    func testOnlyAsManyKeysAsNecessaryBecomePrefixes() {
        let (canvas,scope,buttons) = window(with:842)
        for (count,short) in [(30,28),(57,28),(58,27),(110,26),(138,25),(813,1),(814,0),(841,0),(842,0),(30,28),(26,26)] {
            canvas.present(Array(buttons.prefix(count)),in:scope)
            let keys = canvas.choices.map { $0.0 }
            let singles = Set(keys.filter { $0.count == 1 })
            let pairs = keys.filter { $0.count == 2 }
            XCTAssertEqual(Set(keys).count,min(count,841))
            XCTAssertEqual(singles.count,short,"\(count) targets")
            XCTAssertEqual(pairs.count,keys.count-short)
            XCTAssertTrue(pairs.allSatisfy { !singles.contains(String($0.prefix(1))) })
            XCTAssertTrue(Set(keys.compactMap(\.first)).isDisjoint(with:"JKDUG"))
        }
    }

    @MainActor
    func testSmallWindowsUseSingleKeysFromFirstPreviewThroughFinalScan() {
        let (canvas,scope,buttons) = window(with:29)
        canvas.present(Array(buttons.prefix(8)),in:scope,preview:true)
        let first = canvas.choices.map { $0.0 }
        XCTAssertEqual(first.filter { $0.count == 1 }.count,8)
        canvas.present(Array(buttons.prefix(26)),in:scope,preview:true)
        let preview = canvas.choices.map { $0.0 }
        XCTAssertEqual(preview.filter { $0.count == 1 }.count,26)
        XCTAssertEqual(Array(preview.prefix(8)),first)
        canvas.present(Array(buttons.prefix(26)),in:scope)
        XCTAssertEqual(canvas.choices.map { $0.0 },preview)
        canvas.present(buttons,in:scope)
        XCTAssertEqual(Set(canvas.choices.map { $0.0 }).filter { $0.count == 1 }.count,29)
    }

    @MainActor
    func testOnlyVisibleTargetsCountWhenReopeningALargeWindow() {
        let (canvas,scope,items) = window(with:842)
        canvas.present(Array(items.prefix(841)),in:scope)
        let visible = Array(items.suffix(26))
        canvas.reposition(Array(visible.dropLast()),in:scope)
        XCTAssertEqual(canvas.choices.filter { $0.0.count == 2 }.count,25)
        canvas.hints = []
        canvas.present(visible,in:scope,preview:true)
        let preview = canvas.choices.map { $0.0 }
        XCTAssertEqual(Set(preview).filter { $0.count == 1 }.count,26)
        canvas.present(visible,in:scope)
        XCTAssertEqual(canvas.choices.map { $0.0 },preview)
    }
}

@MainActor
func checkHintLabels() {
    let canvas = Canvas()
    let screen = CGRect(x:0,y:0,width:1200,height:800)
    canvas.grid = Grid(bounds:screen)
    let window = AXUIElementCreateApplication(getpid())
    let scope = WindowScope(pid:getpid(),screen:screen,window:window,document:"first")
    let tab = WindowScope(pid:getpid(),screen:screen,window:window,document:"second")
    let other = WindowScope(pid:getpid(),screen:screen,window:AXUIElementCreateSystemWide(),document:"first")
    func button(_ id: Int, _ position: Int) -> Hint {
        // Distinct accessibility objects, all with the same accessible name.
        Hint(element:AXUIElementCreateApplication(pid_t(10000+id)),
             frame:CGRect(x:position%20*45,y:position/20*25,width:40,height:20),title:"Save")
    }
    func keyMap() -> [Hint.Identity:String] {
        let choices = canvas.choices
        precondition(Set(choices.map { $0.0 }).count == choices.count)
        return Dictionary(uniqueKeysWithValues:choices.map { ($0.1.identity,$0.0) })
    }
    let original = (0..<110).map { button($0,$0) }
    let moved = (-5..<110).map { button($0,$0+5) }
    canvas.present(original,in:HintScope(scope))
    let keys = keyMap()
    canvas.prefix = "5"
    canvas.reposition(Array(original.prefix(28)),in:HintScope(scope))
    precondition(canvas.prefix.isEmpty && keyMap()[original[1].identity] == "S")
    canvas.reposition([],in:HintScope(scope))
    precondition(canvas.choices.isEmpty)
    canvas.reposition([original[1]],in:HintScope(scope))
    precondition(canvas.choices.first?.0 == "S")
    canvas.reposition(original,in:HintScope(scope))
    precondition(keyMap() == keys)
    canvas.hints = []
    canvas.present(Array(original.prefix(30)),in:HintScope(scope),preview:true)
    let early = keyMap()
    canvas.present(moved,in:HintScope(scope))
    let expanded = keyMap()
    precondition(expanded.count == 115 && keys.allSatisfy { expanded[$0.key]?.hasPrefix($0.value) == true })
    precondition(early.allSatisfy { expanded[$0.key]?.hasPrefix($0.value) == true })
    precondition(canvas.choices.first { $0.0 == "A" }?.1.center == moved[5].center)
    canvas.hints = []
    canvas.present(original,in:HintScope(scope))
    precondition(keyMap() == keys)

    let few = Array(original.prefix(29))
    let thirty = Array(original.prefix(30))
    canvas.hints = []
    canvas.present(few,in:HintScope(scope))
    precondition(keyMap().count == 29 && canvas.choices.allSatisfy { $0.0.count == 1 })
    canvas.present(thirty,in:HintScope(scope))
    precondition(keyMap().count == 30 && canvas.choices.filter { $0.0.count == 1 }.count == 28)
    canvas.prefix = "5"
    canvas.present(few,in:HintScope(scope))
    precondition(canvas.prefix.isEmpty && canvas.choices.allSatisfy { $0.0.count == 1 })
    canvas.hints = []
    canvas.present(few,in:HintScope(scope))
    precondition(canvas.choices.allSatisfy { $0.0.count == 1 })

    canvas.present(thirty,in:HintScope(scope))
    canvas.prefix = "5"
    canvas.present(Array(thirty.reversed()),in:HintScope(tab))
    precondition(canvas.prefix.isEmpty && canvas.choices[0].0 == "A")
    canvas.prefix = "5"
    canvas.present(thirty,in:HintScope(other))
    precondition(canvas.prefix.isEmpty && canvas.choices[0].0 == "A")
    precondition(canvas.choices[0].1.identity != thirty.last!.identity)
    canvas.present(thirty,in:HintScope(scope))
    canvas.prefix = "5"
    var replaced = thirty
    replaced[28].webArea = window
    canvas.present(replaced,in:HintScope(scope))
    precondition(canvas.prefix.isEmpty && canvas.choices[28].0 != "5A" && canvas.choices[28].1.webArea == window)
    let full = (0..<HintLabels.limit).map { button($0,$0) }
    let extra = Hint(element:window,frame:full[0].frame,title:"Find beyond limit")
    canvas.present(full + [extra],in:HintScope(scope))
    precondition(keyMap().count == HintLabels.limit)
    precondition(keyMap()[extra.identity] == nil)
    print("Stable labels, delayed results, duplicate titles, key lengths and scope changes OK")
}

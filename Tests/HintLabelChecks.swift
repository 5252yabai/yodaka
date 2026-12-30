@testable import Targeting
@testable import Interaction
import AppKit
@testable import WindowAccess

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
    canvas.prefix = "A"
    canvas.reposition(Array(original.dropFirst()),in:HintScope(scope))
    precondition(canvas.prefix.isEmpty && keyMap()[original[1].identity] == "AS")
    canvas.reposition([],in:HintScope(scope))
    precondition(canvas.choices.isEmpty)
    canvas.reposition([original[1]],in:HintScope(scope))
    precondition(canvas.choices.first?.0 == "AS")
    canvas.reposition(original,in:HintScope(scope))
    precondition(keyMap() == keys)
    canvas.hints = []
    canvas.present(Array(moved.prefix(30)),in:HintScope(scope),preview:true)
    let early = keyMap()
    canvas.present(moved,in:HintScope(scope))
    let expanded = keyMap()
    precondition(expanded.count == 115 && keys.allSatisfy { expanded[$0.key] == $0.value })
    precondition(early.allSatisfy { expanded[$0.key] == $0.value })
    precondition(canvas.choices.first { $0.0 == "AA" }?.1.center == moved[5].center)
    canvas.hints = []
    canvas.present(original,in:HintScope(scope))
    precondition(keyMap() == keys)

    let few = Array(original.prefix(29))
    let thirty = Array(original.prefix(30))
    canvas.hints = []
    canvas.present(few,in:HintScope(scope))
    precondition(keyMap().count == 29 && canvas.choices.allSatisfy { $0.0.count == 1 })
    canvas.present(thirty,in:HintScope(scope))
    precondition(keyMap().count == 30 && canvas.choices.allSatisfy { $0.0.count == 2 })
    canvas.prefix = "S"
    canvas.present(few,in:HintScope(scope))
    precondition(canvas.prefix.isEmpty && canvas.choices.allSatisfy { $0.0.count == 2 })
    canvas.hints = []
    canvas.present(few,in:HintScope(scope))
    precondition(canvas.choices.allSatisfy { $0.0.count == 1 })

    canvas.present(thirty,in:HintScope(scope))
    canvas.prefix = "A"
    canvas.present(Array(thirty.reversed()),in:HintScope(tab))
    precondition(canvas.prefix.isEmpty && canvas.choices[0].0 == "AA")
    canvas.prefix = "A"
    canvas.present(thirty,in:HintScope(other))
    precondition(canvas.prefix.isEmpty && canvas.choices[0].0 == "AA")
    precondition(canvas.choices[0].1.identity != thirty.last!.identity)
    canvas.present(thirty,in:HintScope(scope))
    canvas.prefix = "A"
    var replaced = thirty
    replaced[0].webArea = window
    canvas.present(replaced,in:HintScope(scope))
    precondition(canvas.prefix.isEmpty && canvas.choices[0].0 != "AA")
    let full = (0..<HintLabels.limit).map { button($0,$0) }
    let extra = Hint(element:window,frame:full[0].frame,title:"Find beyond limit")
    canvas.present(full + [extra],in:HintScope(scope))
    precondition(keyMap().count == HintLabels.limit)
    precondition(keyMap()[extra.identity] == nil)
    print("Stable labels, delayed results, duplicate titles, key lengths and scope changes OK")
}

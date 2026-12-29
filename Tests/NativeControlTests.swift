@testable import Targeting
import AppKit

func checkNativeControls() {
    let row = AXUIElementCreateApplication(730000)
    let cell = AXUIElementCreateApplication(730001)
    let other = AXUIElementCreateApplication(730002)
    var name = "Terminal"
    var cells = [cell]
    var selectable = true
    var editable = true
    var subrole = "AXToggle"
    func target(_ role: String) -> Hint.NativeControl? {
        Hint.nativeControl(cell,role:role,read:{ element,key in
            switch (element,key) {
            case (cell,kAXDescriptionAttribute): return name as CFString
            case (cell,kAXParentAttribute): return row
            case (row,kAXSubroleAttribute): return "AXTableRow" as CFString
            case (row,kAXChildrenAttribute): return cells as CFArray
            case (cell,kAXSubroleAttribute): return subrole as CFString
            default: return nil
            }
        },settable:{ element,key in
            (element == row && key == kAXSelectedAttribute && selectable) ||
            (element == cell && key == kAXValueAttribute && editable)
        })
    }
    let hint = Hint(element:cell,frame:CGRect(x:8,y:319,width:207,height:30),title:name,native:target(kAXCellRole))
    precondition(hint.native == .cell("Terminal"))
    func hit(_ role: String, owner: AXUIElement, press: Bool = false) -> Hint.Hit {
        hint.classifyHit(other,role:{ _ in role },parent:{ _ in owner },press:{ _ in press })
    }
    precondition(hit(kAXStaticTextRole,owner:cell) == .match)
    precondition(hit(kAXImageRole,owner:cell,press:true) == .miss)
    precondition(hit(kAXStaticTextRole,owner:row) == .miss)
    precondition(hit(kAXCheckBoxRole,owner:cell) == .miss)
    precondition(hint.select(moveOnly:false,right:false,double:false,current:{ true },valid:{ true },
                             press:{ _ in preconditionFailure() }) == .pointer)
    name = ""
    precondition(target(kAXCellRole) == nil)
    name = "General"
    selectable = false
    precondition(target(kAXCellRole) == nil)
    selectable = true
    cells.append(other)
    precondition(target(kAXCellRole) == nil)
    precondition(target(kAXTextAreaRole) == .textArea)
    editable = false
    precondition(target(kAXTextAreaRole) == nil)
    precondition(target(kAXCheckBoxRole) == .toggle)
    subrole = ""
    precondition(target(kAXCheckBoxRole) == nil)
    precondition(target(kAXStaticTextRole) == nil)
    print("Native settings sidebar, editable search and toggles without AXPress OK")
}

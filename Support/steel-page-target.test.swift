import Foundation
@main struct SteelPageTargetTests {
    static func main() {
        let blank = SteelPageTarget(id:"C", title:"", url:"about:blank")
        let selected = SteelPageTarget(id:"A", title:"Minesweeper", url:"https://example.com/game")
        let other = SteelPageTarget(id:"B", title:"Another", url:"https://other.example/")
        let pages = [selected, other, blank]
        precondition(SteelPageSelection.select(pages, preferredID:"A") == selected)
        precondition(SteelPageSelection.select(Array(pages.reversed()), preferredURL:selected.url) == selected)
        precondition(SteelPageSelection.select([selected,blank]) == selected)
        precondition(SteelPageSelection.select([blank,selected], preferredURL:"about:blank") == selected)
        precondition(SteelPageSelection.select([blank,selected], preferredID:"C") == blank)
        precondition(SteelPageSelection.select(pages, preferredURL:"https://stale.example/") == nil)
        precondition(SteelPageSelection.select([selected,SteelPageTarget(id:"D",title:"Duplicate",url:selected.url)], preferredURL:selected.url) == nil)
        precondition(SteelPageSelection.select(pages, heldID:"B", preferredID:"A") == other)
        precondition(SteelPageSelection.select([blank]) == blank)
        precondition(SteelPageSelection.select([blank], preferredID:"") == blank)
        precondition(SteelPageSelection.select([blank], preferredURL:selected.url) == nil)
        precondition(SteelPageSelection.select([blank], preferredID:selected.id) == nil)
        precondition(SteelPageSelection.select([]) == nil)
        print("Steel exact CDP target and URL selection, blank avoidance, scope and ambiguity safety passed.")
    }
}

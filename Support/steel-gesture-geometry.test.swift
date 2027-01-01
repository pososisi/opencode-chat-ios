import Foundation

@main struct SteelGestureGeometryTest {
    static func main() {
        let viewport = CGSize(width:900,height:1600)
        let handset = CGRect(x:0,y:0,width:400,height:700)
        let (fitted, _) = SteelGestureGeometry.frame(image:viewport,in:handset,zoom:1,offset:.zero)
        let center = SteelGestureGeometry.point(CGPoint(x:200,y:350),imageRect:fitted,viewport:viewport)!
        precondition(abs(center.x-450)<0.001 && abs(center.y-800)<0.001)
        precondition(SteelGestureGeometry.point(CGPoint(x:1,y:350),imageRect:fitted,viewport:viewport) == nil)
        let (zoomed, offset) = SteelGestureGeometry.frame(image:viewport,in:handset,zoom:2,offset:CGPoint(x:100,y:-120))
        let p = SteelGestureGeometry.point(CGPoint(x:zoomed.minX+zoomed.width*0.25,y:zoomed.minY+zoomed.height*0.4),
            imageRect:zoomed,viewport:viewport)!
        precondition(abs(p.x-225)<0.001 && abs(p.y-640)<0.001)
        precondition(offset == CGPoint(x:100,y:-120))
        let w = SteelGestureGeometry.wheel(from:CGPoint(x:100,y:100),to:CGPoint(x:100,y:30),imageRect:zoomed,viewport:viewport)
        precondition(abs(w.x)<0.001 && abs(w.y-80)<0.001)
        let clipped = SteelGestureGeometry.point(CGPoint(x:zoomed.maxX+1000,y:zoomed.maxY+1000),imageRect:zoomed,viewport:viewport,clamp:true)!
        precondition(clipped == CGPoint(x:899,y:1599))
        precondition(SteelGestureGeometry.sameAspect(CGSize(width:450,height:800),viewport))
        precondition(!SteelGestureGeometry.sameAspect(CGSize(width:1600,height:900),viewport))
        precondition(!SteelGestureGeometry.sameAspect(.zero,viewport))
        precondition(!SteelGestureGeometry.validPoint(CGPoint(x: CGFloat.nan,y:1),viewport:viewport))
        precondition(!SteelGestureGeometry.validPoint(CGPoint(x:900,y:20),viewport:viewport))
        precondition(SteelGestureGeometry.clamp(CGPoint(x:-10,y:2000),viewport:viewport) == CGPoint(x:0,y:1599))
        // Motion coalesces only within a gesture; down/up and other actions
        // remain ordered barriers. Full queues never discard a drag release.
        var queue = SteelInputBuffer()
        precondition(queue.append(.dragBegin(CGPoint(x:1,y:1))))
        for i in 0..<40 { precondition(queue.append(.dragMove(CGPoint(x:CGFloat(i),y:CGFloat(i))))) }
        precondition(queue.events.count == 2)
        precondition(queue.append(.dragEnd(CGPoint(x:39,y:39))))
        for _ in 0..<40 {
            precondition(queue.append(.wheel(point:CGPoint(x:1,y:1),delta:CGPoint(x:20,y:100))))
        }
        precondition(queue.events.count == 4)
        if case .dragBegin(let down)? = queue.pop() { precondition(down == CGPoint(x:1,y:1)) }
        else { preconditionFailure("missing drag down") }
        if case .dragMove(let move)? = queue.pop() { precondition(move == CGPoint(x:39,y:39)) }
        else { preconditionFailure("missing coalesced drag move") }
        if case .dragEnd? = queue.pop() {} else { preconditionFailure("missing drag up") }
        if case .wheel(_,let delta)? = queue.pop() { precondition(delta == CGPoint(x:800,y:4000)) }
        else { preconditionFailure("missing coalesced wheel") }
        for _ in 0..<SteelInputBuffer.capacity { precondition(queue.append(.action { _ in })) }
        precondition(!queue.append(.dragBegin(.zero)))
        precondition(queue.append(.dragEnd(.zero)))
        precondition(queue.events.count == SteelInputBuffer.capacity + 1)
        queue.removeAll(); precondition(queue.events.isEmpty)
        print("Steel owner gesture geometry and bounded pointer sequence passed")
    }
}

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
        print("Steel owner gesture geometry passed")
    }
}

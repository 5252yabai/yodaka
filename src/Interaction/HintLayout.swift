import AppKit
import Targeting

struct HintLayout {
    let badges: [CGRect]
    let guide: CGRect

    static func guideFrame(in bounds: CGRect, size: CGSize, avoiding point: CGPoint? = nil,
                           targets: [CGRect] = [], compactWidth: CGFloat? = nil, keeping anchor: CGRect? = nil) -> CGRect {
        let inset = bounds.insetBy(dx:16,dy:16)
        let center = CGRect(x:(inset.midX-size.width/2).rounded(),y:inset.maxY-size.height,
                            width:size.width,height:size.height)
        if let point, center.insetBy(dx:-16,dy:-16).contains(point) {
            return center.offsetBy(dx:0,dy:bounds.minY+40-center.minY)
        }
        if let anchor {
            if anchor.minX == inset.minX { return center.offsetBy(dx:inset.minX-center.minX,dy:0) }
            if anchor.maxX == inset.maxX { return center.offsetBy(dx:inset.maxX-center.maxX,dy:0) }
            return center
        }
        guard !targets.isEmpty else { return center }
        // Choose an anchor once from the compact footprint. Expanding help
        // must not jump from one corner to another as its width changes.
        let width = compactWidth ?? size.width
        let anchors: [CGFloat] = [0.5,0,1]
        func position(_ anchor: CGFloat, _ width: CGFloat) -> CGRect {
            CGRect(x:(inset.minX+anchor*(inset.width-width)).rounded(),y:center.minY,width:width,height:size.height)
        }
        func coverage(_ anchor: CGFloat) -> Int {
            let rect = position(anchor,width)
            return targets.filter { $0.intersects(rect) }.count
        }
        let best = anchors.min { coverage($0) < coverage($1) }!
        return position(best,size.width)
    }

    init(_ entries: [(String,Hint)], bounds: CGRect, guideSize: CGSize, compactWidth: CGFloat? = nil,
         pinnedGuide: CGRect? = nil) {
        // Code order stays fixed when more controls arrive above the first batch.
        let order = entries.indices.sorted { entries[$0].1.frame.minY < entries[$1].1.frame.minY }
        let frames = order.map { entries[$0].1.frame }
        let safe = bounds.insetBy(dx:3,dy:3)
        let bar = Self.guideFrame(in:bounds,size:guideSize,targets:frames,compactWidth:compactWidth,keeping:pinnedGuide)
        guide = bar
        var taken = [bar]
        var boxes = Array(repeating:CGRect.zero,count:entries.count)
        func free(_ rect: CGRect) -> Bool {
            let padded = rect.insetBy(dx:-2,dy:-2)
            return !taken.contains { $0.intersects(padded) }
        }
        var row = 0
        while row < entries.count {
            var end = row+1
            let top = frames[row].minY
            while end < entries.count && frames[end].minY-top <= 2 { end += 1 }
            // Place small controls (e.g. disclosure arrows) before the rows containing them.
            let indices = (row..<end).sorted {
                (frames[$0].width,frames[$0].minX) < (frames[$1].width,frames[$1].minX)
            }
            for i in indices {
                let width: CGFloat = entries[order[i]].0.count == 2 ? 20 : 17
                func box(_ x: CGFloat, _ y: CGFloat) -> CGRect {
                    CGRect(x:min(max(x,safe.minX),safe.maxX-width).rounded(),
                           y:min(max(y,safe.minY),safe.maxY-16).rounded(),width:width,height:16)
                }
                let x = frames[i].minX
                let options = [box(x,top),box(x+7,top),box(x-7,top)]
                var chosen = options.first(where:free)
                if chosen == nil, frames[i].width >= width * 2 + 2 {
                    for offset in stride(from:width+2,through:frames[i].width-width,by:width+2) {
                        let candidate = box(x+offset,top)
                        if free(candidate) { chosen = candidate; break }
                    }
                }
                if chosen == nil {
                    for n in 1...Int(bounds.height/19+1) {
                        let offset = CGFloat(n)*19
                        chosen = [box(x,top+offset),box(x,top-offset)].first(where:free)
                        if chosen != nil { break }
                    }
                }
                let rect = chosen ?? options[0]
                taken.append(rect)
                boxes[order[i]] = rect
            }
            row = end
        }
        badges = boxes
    }
}

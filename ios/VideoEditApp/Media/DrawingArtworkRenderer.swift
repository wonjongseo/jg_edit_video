import Foundation
import CoreGraphics
import AVFoundation

enum DrawingArtworkRenderer {
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 36*1024*1024
        cache.countLimit = 16
        return cache
    }()

    static func pathPoints(_ stroke: DrawingStroke, rect: CGRect) -> [CGPoint] {
        let points = stroke.points.map { $0.location(in: rect) }
        guard stroke.tool.isShape, let a = points.first, let b = points.last else { return points }
        let r = CGRect(x: min(a.x,b.x), y: min(a.y,b.y), width: abs(a.x-b.x), height: abs(a.y-b.y))
        switch stroke.tool {
        case .rectangle: return [a, CGPoint(x:b.x,y:a.y), b, CGPoint(x:a.x,y:b.y), a]
        case .ellipse:
            return (0...64).map { i in
                let angle = CGFloat(i)*2*CGFloat.pi/64
                return CGPoint(x:r.midX+cos(angle)*r.width/2,y:r.midY+sin(angle)*r.height/2)
            }
        case .arrow:
            let angle = atan2(b.y-a.y,b.x-a.x)
            let length = min(hypot(b.x-a.x,b.y-a.y)*0.35,max(8, min(rect.width,rect.height)*stroke.width*4))
            return [a,b,CGPoint(x:b.x-length*cos(angle-0.55),y:b.y-length*sin(angle-0.55)),
                    b,CGPoint(x:b.x-length*cos(angle+0.55),y:b.y-length*sin(angle+0.55))]
        default: return [a,b]
        }
    }

    static func draw(_ stroke: DrawingStroke, in context: CGContext, rect: CGRect, fraction: Double = 1) {
        guard fraction > 0, stroke.width.isFinite, stroke.opacity.isFinite,
              ![.eraseStroke,.eyedropper].contains(stroke.tool) else { return }
        var pts = pathPoints(stroke,rect:rect)
        guard !pts.isEmpty, pts.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return }
        if fraction < 1, pts.count > 1 {
            let cursor = min(Double(pts.count-1), max(0,fraction*Double(pts.count-1)))
            let index = Int(cursor)
            let t = cursor-Double(index)
            let a = pts[index], b = pts[min(index+1,pts.count-1)]
            pts = Array(pts.prefix(index+1)) + [CGPoint(x:a.x+(b.x-a.x)*t,y:a.y+(b.y-a.y)*t)]
        }
        let width = min(rect.width,rect.height)*min(0.12,max(0.0005,stroke.width))
        let rgb = UInt(stroke.color,radix:16) ?? 0xFFFFFF
        let alpha = min(1,max(0,stroke.opacity)) * (stroke.tool == .highlighter ? 0.42 : 1)
        let color = CGColor(red:CGFloat((rgb>>16)&255)/255,green:CGFloat((rgb>>8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.round); context.setLineJoin(.round)
        if stroke.tool == .eraser {
            context.setBlendMode(.clear)
        } else {
            // 투명 획의 자기 교차는 한 번만 합성한다.
            context.setAlpha(alpha)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            if stroke.tool == .neon { context.setShadow(offset:.zero,blur:width*1.8,color:color) }
            if stroke.tool == .brush { context.setShadow(offset:.zero,blur:width*0.35,color:color.copy(alpha:0.55)) }
        }
        context.setStrokeColor(color); context.setFillColor(color)
        func segment(_ a:CGPoint,_ b:CGPoint,_ w:CGFloat) {
            context.setLineWidth(w)
            context.beginPath(); context.move(to:a); context.addLine(to:b); context.strokePath()
        }
        if pts.count == 1 {
            let r = width/2
            context.fillEllipse(in:CGRect(x:pts[0].x-r,y:pts[0].y-r,width:width,height:width))
        } else if stroke.tool == .pen || stroke.tool == .brush {
            for i in 1..<pts.count {
                let pressure = stroke.points[min(i,stroke.points.count-1)].pressure
                let factor = pressure.isFinite ? min(1,max(0.2,pressure)) : 1
                segment(pts[i-1],pts[i],width*factor)
            }
        } else {
            context.setLineWidth(width); context.beginPath(); context.addLines(between:pts); context.strokePath()
        }
        if stroke.tool != .eraser { context.endTransparencyLayer() }
    }

    static func image(_ document: DrawingDocument, size: CGSize, progress: Double = 1, cached: Bool = true) -> CGImage? {
        guard size.width.isFinite,size.height.isFinite,size.width>0,size.height>0,
              size.width<=8192,size.height<=8192,document.strokes.count<=DrawingDocument.maximumStrokes,
              document.pointCount<=DrawingDocument.maximumPoints else { return nil }
        let width = max(1,Int(size.width.rounded())), height = max(1,Int(size.height.rounded()))
        let step = Int((min(1,max(0,progress.isFinite ? progress : 1))*1000).rounded())
        let key = "\(document.revision.uuidString)|\(width)x\(height)|\(step)" as NSString
        if cached, let image = cache.object(forKey:key) { return image }
        guard let colors = CGColorSpace(name:CGColorSpace.sRGB),
              let context = CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
                space:colors,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x:0,y:CGFloat(height)); context.scaleBy(x:1,y:-1)
        let rect = CGRect(x:0,y:0,width:width,height:height)
        let count = document.strokes.reduce(0) { $0 + max(1,$1.points.count) }
        var remaining = Double(count)*Double(step)/1000
        for stroke in document.strokes {
            let length = Double(max(1,stroke.points.count))
            guard remaining > 0 else { break }
            draw(stroke,in:context,rect:rect,fraction:min(1,remaining/length))
            remaining -= length
        }
        guard let image = context.makeImage() else { return nil }
        if cached { cache.setObject(image,forKey:key,cost:image.bytesPerRow*image.height) }
        return image
    }
}

@MainActor
enum FrameCaptureService {
    static func render(project: EditProject, library: ProjectLibrary, time: Double, quality: ExportQuality, full: Bool) async throws -> CGImage {
        let composition = try await CompositionBuilder.make(project:project,library:library,quality:quality,
            includeOverlays:true,forceCustomVideoComposition:true,usePreviewProxies:false,exportColor:.sdr)
        try Task.checkCancellation()
        // 캡처는 원본 디코드 및 실제 출력 픽셀. 미리보기의 1280 제한·근접 프레임 폴백과 분리.
        let renderer = EditorPausedFrameRenderer()
        let safeTime = min(max(0,time),max(0,composition.composition.duration.seconds-1.0/600))
        return try await renderer.frame(asset:composition.composition,videoComposition:composition.videoComposition,
            time:safeTime,quality:full ? .capture : .precise)
    }
}


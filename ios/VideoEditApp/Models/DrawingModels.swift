import Foundation
import CoreGraphics

// 원본 미디어와 독립된 정규화 벡터 획. 편집기/내보내기 모두 같은 렌더러를 사용한다.
enum DrawingTool: String, Codable, CaseIterable, Sendable {
    case pen, brush, highlighter, neon, line, arrow, ellipse, rectangle, eraser, eraseStroke, eyedropper
    var title: AppString {
        switch self {
        case .pen: return .drawPen
        case .brush: return .drawBrush
        case .highlighter: return .drawHighlighter
        case .neon: return .drawNeon
        case .line: return .drawLine
        case .arrow: return .drawArrow
        case .ellipse: return .drawEllipse
        case .rectangle: return .drawRectangle
        case .eraser: return .drawEraser
        case .eraseStroke: return .drawEraseStroke
        case .eyedropper: return .drawEyedropper
        }
    }
    var icon: String {
        switch self {
        case .pen: return "pencil.tip"
        case .brush: return "paintbrush"
        case .highlighter: return "highlighter"
        case .neon: return "sparkle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .ellipse: return "circle"
        case .rectangle: return "rectangle"
        case .eraser: return "eraser"
        case .eraseStroke: return "eraser.fill"
        case .eyedropper: return "eyedropper"
        }
    }
    var isShape: Bool { [.line, .arrow, .ellipse, .rectangle].contains(self) }
}

struct DrawingPoint: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var pressure: Double = 1
    func location(in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + min(1,max(0,x))*rect.width,
                y: rect.minY + min(1,max(0,y))*rect.height)
    }
}

struct DrawingStroke: Codable, Hashable, Sendable {
    var tool: DrawingTool
    var color: String
    var width: Double // 짧은 캔버스 변 대비 비율
    var opacity: Double
    var points: [DrawingPoint]
    // 기존 저장 획의 모양을 유지하고 신규 획만 개선된 렌더러를 사용합니다.
    static let currentRenderStyleVersion = 2
    var renderStyleVersion: Int? = nil
    var usesEnhancedStyle: Bool { (renderStyleVersion ?? 1) >= Self.currentRenderStyleVersion }
    var hitWidthMultiplier: Double {
        guard usesEnhancedStyle else { return 1 }
        switch tool {
        case .brush: return 1.9
        case .neon: return 4
        default: return 1
        }
    }
}

struct DrawingBounds: Codable, Hashable, Sendable {
    var left: Double, top: Double, right: Double, bottom: Double
    func rect(in rect:CGRect)->CGRect {
        let l=min(1,max(0,left)),t=min(1,max(0,top)),r=min(1,max(l,right)),b=min(1,max(t,bottom))
        return CGRect(x:rect.minX+l*rect.width,y:rect.minY+t*rect.height,width:(r-l)*rect.width,height:(b-t)*rect.height)
    }
}

struct DrawingDocument: Codable, Hashable, Sendable {
    static let maximumStrokes = 256
    static let maximumPoints = 32768
    var revision = UUID()
    var strokes: [DrawingStroke] = []
    var revealDuration: Double? = nil
    var hitBounds: DrawingBounds? = nil
    var pointCount: Int { strokes.reduce(0) { $0 + $1.points.count } }
    mutating func changed() {
        revision = UUID()
        var bounds: DrawingBounds?
        for stroke in strokes where stroke.tool != .eraser {
            let margin = min(0.2,max(0.02,stroke.width*5))
            for p in stroke.points where p.x.isFinite && p.y.isFinite {
                if let b=bounds {
                    bounds=DrawingBounds(left:min(b.left,p.x-margin),top:min(b.top,p.y-margin),right:max(b.right,p.x+margin),bottom:max(b.bottom,p.y+margin))
                } else { bounds=DrawingBounds(left:p.x-margin,top:p.y-margin,right:p.x+margin,bottom:p.y+margin) }
            }
        }
        hitBounds=bounds
    }
    var hasContent: Bool { strokes.contains { $0.tool != .eraser && !$0.points.isEmpty } }

    // 점과 선의 거리로 획 단위 지우기. 원/사각형/화살표도 실제 윤곽을 검사한다.
    func strokeIndex(at point: DrawingPoint, size: CGSize) -> Int? {
        let rect = CGRect(origin: .zero, size: size)
        let p = point.location(in: rect)
        for i in strokes.indices.reversed() where strokes[i].tool != .eraser {
            let stroke = strokes[i]
            let points = DrawingArtworkRenderer.pathPoints(stroke, rect: rect)
            let radius = max(12, min(size.width,size.height)*min(0.12,max(0.0005,stroke.width))*stroke.hitWidthMultiplier*0.5+6)
            if points.contains(where: { hypot($0.x-p.x,$0.y-p.y) <= radius }) { return i }
            for (a,b) in zip(points,points.dropFirst()) {
                let dx = b.x-a.x, dy = b.y-a.y
                let t = min(1,max(0,((p.x-a.x)*dx+(p.y-a.y)*dy)/max(0.0001,dx*dx+dy*dy)))
                if hypot(p.x-a.x-t*dx,p.y-a.y-t*dy) <= radius { return i }
            }
        }
        return nil
    }
}

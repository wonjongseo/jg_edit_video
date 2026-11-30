import AVFoundation
import CoreImage
import UIKit

// 실제 합성과 샘플 목록에서 같은 두 프레임 전환 함수를 사용합니다.
enum TransitionRenderer {
    static func render(_ kind: String, from a: CIImage, to b: CIImage, bounds: CGRect, progress: Double) -> CIImage {
        guard progress.isFinite, bounds.width > 0, bounds.height > 0 else { return a.cropped(to: bounds) }
        let p = CGFloat(min(1,max(0,progress)))
        if p <= 0 { return a.cropped(to: bounds) }
        if p >= 1 { return b.cropped(to: bounds) }
        let t = p * p * (3 - 2 * p)
        let peak = sin(p * .pi)
        let w = bounds.width, h = bounds.height
        let center = CIVector(x: bounds.midX, y: bounds.midY)

        func solid(_ color: CIColor) -> CIImage { CIImage(color: color).cropped(to: bounds) }
        func maskBlend(_ foreground: CIImage, over background: CIImage, mask: CIImage) -> CIImage {
            foreground.applyingFilter("CIBlendWithMask", parameters: [
                kCIInputBackgroundImageKey: background, kCIInputMaskImageKey: mask
            ]).cropped(to: bounds)
        }
        func blend(_ first: CIImage, _ second: CIImage, _ amount: CGFloat) -> CIImage {
            let value = min(1,max(0,amount))
            return maskBlend(second, over: first, mask: solid(CIColor(red: value, green: value, blue: value)))
        }
        func moved(_ image: CIImage, x: CGFloat, y: CGFloat) -> CIImage {
            image.transformed(by: CGAffineTransform(translationX: x, y: y))
        }
        func transformed(_ image: CIImage, scale: CGFloat, angle: CGFloat = 0) -> CIImage {
            image.transformed(by: CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY)
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(rotationAngle: angle))
                .concatenating(CGAffineTransform(translationX: bounds.midX, y: bounds.midY)))
        }
        func rectMask(_ rect: CGRect) -> CIImage {
            solid(.white).cropped(to: rect.intersection(bounds)).composited(over: solid(.black)).cropped(to: bounds)
        }
        func reveal(_ rect: CGRect) -> CIImage { maskBlend(b, over: a, mask: rectMask(rect)) }
        func gradientMask(_ point0: CIVector, _ point1: CIVector) -> CIImage? {
            CIFilter(name: "CILinearGradient", parameters: ["inputPoint0":point0,"inputPoint1":point1,
                "inputColor0":CIColor.white,"inputColor1":CIColor.black])?.outputImage?.cropped(to: bounds)
        }
        func effect(_ image: CIImage, _ name: String, _ params: [String: Any]) -> CIImage {
            image.clampedToExtent().applyingFilter(name, parameters: params).cropped(to: bounds)
        }
        func direction(_ id: String) -> CGPoint {
            if id.hasSuffix("diagonal") { return CGPoint(x: -w, y: h) }
            if id.hasSuffix("left") { return CGPoint(x: -w,y: 0) }
            if id.hasSuffix("right") { return CGPoint(x: w,y: 0) }
            if id.hasSuffix("up") { return CGPoint(x: 0,y: h) }
            return CGPoint(x: 0,y: -h)
        }
        if kind.hasPrefix("slide_") || kind.hasPrefix("cover_") || kind.hasPrefix("reveal_") {
            let d = direction(kind)
            let old = moved(a, x: d.x * t, y: d.y * t)
            let new = moved(b, x: -d.x * (1-t), y: -d.y * (1-t))
            if kind.hasPrefix("cover_") { return new.composited(over: a).cropped(to: bounds) }
            if kind.hasPrefix("reveal_") { return old.composited(over: b).cropped(to: bounds) }
            // 대각선 이동의 빈 모서리도 검정 대신 다음 장면으로 채웁니다.
            return new.composited(over: old.composited(over: b)).cropped(to: bounds)
        }
        switch kind {
        case "fade_black", "fade_white", "fade_gray":
            let color: CIColor = kind == "fade_black" ? .black : (kind == "fade_white" ? .white : CIColor(red: 0.5,green: 0.5,blue: 0.5))
            let middle = solid(color)
            return p < 0.5 ? blend(a,middle,p*2) : blend(middle,b,(p-0.5)*2)
        case "flash", "soft_flash", "film_burn":
            let light: CIColor = kind == "film_burn" ? CIColor(red: 1, green: 0.68, blue: 0.28) : .white
            let amount = kind == "flash" ? pow(peak, 10) : (kind == "film_burn" ? pow(peak,3)*0.72 : peak*0.55)
            return blend(blend(a,b,t),solid(light),amount)
        case "wipe": return reveal(CGRect(x: bounds.minX,y: bounds.minY,width: w*t,height: h))
        case "wipe_right": return reveal(CGRect(x: bounds.maxX-w*t,y: bounds.minY,width: w*t,height: h))
        case "wipe_up": return reveal(CGRect(x: bounds.minX,y: bounds.minY,width: w,height: h*t))
        case "wipe_down": return reveal(CGRect(x: bounds.minX,y: bounds.maxY-h*t,width: w,height: h*t))
        case "split_horizontal": return reveal(CGRect(x: bounds.midX-w*t/2,y: bounds.minY,width: w*t,height: h))
        case "split_vertical": return reveal(CGRect(x: bounds.minX,y: bounds.midY-h*t/2,width: w,height: h*t))
        case "box_open": return reveal(CGRect(x: bounds.midX-w*t/2,y: bounds.midY-h*t/2,width: w*t,height: h*t))
        case "wipe_soft", "wipe_diagonal":
            let soft = max(1, w * (kind == "wipe_soft" ? 0.14 : 0.014))
            let diagonal: CGFloat = kind == "wipe_diagonal" ? 1 : 0
            let span = w + h * diagonal
            let edge = bounds.minX + t * (span + soft) - soft/2
            let start = CIVector(x: edge-soft/2,y: bounds.minY)
            let end = CIVector(x: edge+soft/2,y: bounds.minY + soft*diagonal)
            if let mask = gradientMask(start,end) { return maskBlend(b,over:a,mask:mask) }
            return blend(a,b,t)
        case "iris_open","iris_close":
            let radius = hypot(w,h)/2
            let r = max(0, radius * (kind == "iris_open" ? t : 1-t))
            let edge = max(1, min(w,h)/100)
            let first: CIColor = kind == "iris_open" ? .white : .black
            let last: CIColor = kind == "iris_open" ? .black : .white
            if let mask = CIFilter(name: "CIRadialGradient", parameters: [
                "inputCenter":center,"inputRadius0":max(0,r-edge),"inputRadius1":r+edge,
                "inputColor0":first,"inputColor1":last])?.outputImage {
                return maskBlend(b,over:a,mask:mask.cropped(to:bounds))
            }
            return blend(a,b,t)
        case "diamond":
            let side = (w+h) / sqrt(2) * t
            let square = CIImage(color: .white).cropped(to: CGRect(x: -side/2,y: -side/2,width: side,height: side))
                .transformed(by: CGAffineTransform(rotationAngle: .pi/4).concatenating(CGAffineTransform(translationX: bounds.midX,y: bounds.midY)))
            return maskBlend(b,over:a,mask:square.composited(over:solid(.black)).cropped(to:bounds))
        case "blinds_vertical","blinds_horizontal","checker":
            let columns = kind == "blinds_horizontal" ? 1 : (kind == "checker" ? 6 : 10)
            let rows = kind == "blinds_vertical" ? 1 : (kind == "checker" ? 4 : 10)
            let cellW = w/CGFloat(columns), cellH = h/CGFloat(rows)
            var output = a
            for row in 0..<rows {
                for col in 0..<columns {
                    let x = bounds.minX + CGFloat(col)*cellW, y = bounds.minY + CGFloat(row)*cellH
                    let amount = kind == "checker" ? min(1,max(0,t*1.4 - ((row+col)%2 == 0 ? 0 : 0.4))) : t
                    let rect = CGRect(x: x,y: y,width: cellW*(kind == "blinds_horizontal" ? 1 : amount),
                                      height: cellH*(kind == "blinds_vertical" ? 1 : kind == "checker" ? amount : t))
                    if rect.width > 0, rect.height > 0 { output = b.cropped(to:rect).composited(over:output) }
                }
            }
            return output.cropped(to:bounds)
        case "zoom","zoom_out","zoom_cross","spin","spin_reverse","spin_zoom":
            let base = blend(a,b,t)
            if kind == "zoom" {
                return blend(transformed(a,scale:1+0.35*t).composited(over:base), transformed(b,scale:0.65+0.35*t).composited(over:base),t)
            }
            if kind == "zoom_out" {
                return blend(transformed(a,scale:1-0.28*t).composited(over:base),transformed(b,scale:1+0.55*(1-t)).composited(over:base),t)
            }
            if kind == "zoom_cross" {
                return blend(transformed(a,scale:1+0.8*t).composited(over:base),transformed(b,scale:1+0.8*(1-t)).composited(over:base),t)
            }
            let sign: CGFloat = kind == "spin_reverse" ? -1 : 1
            let angle = kind == "spin_zoom" ? CGFloat.pi : CGFloat.pi/2
            let scale = 1 + 0.6*peak
            let old = transformed(a,scale:scale,angle:sign*angle*t).composited(over:base)
            let new = transformed(b,scale:scale,angle:-sign*angle*(1-t)).composited(over:base)
            return blend(old,new,t)
        case "blur","motion_blur_x","motion_blur_y","pixel","ripple","shake","glitch":
            let base = blend(a,b,t)
            let radius = max(1,min(w,h)*0.075*peak)
            if kind == "blur" { return effect(base,"CIGaussianBlur",[kCIInputRadiusKey:radius]) }
            if kind.hasPrefix("motion_blur") {
                return effect(base,"CIMotionBlur",[kCIInputRadiusKey:radius*1.7,"inputAngle":kind == "motion_blur_x" ? 0.0 : Double.pi/2])
            }
            if kind == "pixel" { return effect(base,"CIPixellate",["inputCenter":center,"inputScale":1+radius]) }
            if kind == "ripple" {
                return effect(base,"CIBumpDistortion",["inputCenter":center,"inputRadius":hypot(w,h)*0.6,"inputScale":0.7*peak])
            }
            let shift = sin(p * .pi * 19)*w*0.045*peak
            let vertical = cos(p * .pi * 15)*h*0.025*peak
            let shaken = moved(transformed(base,scale:1+0.14*peak),x:shift,y:vertical).composited(over:base)
            if kind == "shake" { return shaken.cropped(to:bounds) }
            let red = moved(shaken.applyingFilter("CIColorMatrix",parameters:[
                "inputGVector":CIVector(x:0,y:0,z:0,w:0),"inputBVector":CIVector(x:0,y:0,z:0,w:0)]), x:radius*0.5,y:0)
            let cyan = shaken.applyingFilter("CIColorMatrix",parameters:["inputRVector":CIVector(x:0,y:0,z:0,w:0)])
            let rgb = red.applyingFilter("CIAdditionCompositing",parameters:[kCIInputBackgroundImageKey:cyan]).cropped(to:bounds)
            return blend(shaken,rgb,peak*0.75)
        default: return blend(a,b,t)
        }
    }
}

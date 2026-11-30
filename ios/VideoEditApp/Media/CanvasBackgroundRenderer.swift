import AVFoundation
import CoreImage
import UIKit

// 배경 카드와 합성은 동일한 배경 ID, 색상 및 각도를 사용합니다.
enum CanvasBackgroundRenderer {
    static func color(_ hex: String) -> CIColor {
        let rgb = UInt32(hex, radix: 16) ?? 0
        return CIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                       green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255)
    }

    static func render(_ style: CanvasBackdrop, source: CIImage, photo: CIImage?, bounds: CGRect, legacy: String? = nil) -> CIImage {
        let black = CIImage(color: .black).cropped(to: bounds)
        func filled(_ image: CIImage) -> CIImage {
            let rect = image.extent
            guard rect.width > 0, rect.height > 0 else { return black }
            let scale = max(bounds.width / rect.width, bounds.height / rect.height)
            return image.transformed(by: CGAffineTransform(translationX: -rect.midX, y: -rect.midY)
                .scaledThenCentered(scale, bounds)).cropped(to: bounds)
        }
        // 이전 프로젝트는 기존 색상/방향/흐림 정도를 정확히 유지합니다.
        if let legacy {
            let colors: (CIColor, CIColor)?
            switch legacy {
            case "gradient_sunset": colors = (CIColor(red: 1, green: 0.48, blue: 0.36), CIColor(red: 0.52, green: 0.26, blue: 0.68))
            case "gradient_ocean": colors = (CIColor(red: 0.16, green: 0.38, blue: 0.68), CIColor(red: 0.25, green: 0.75, blue: 0.72))
            case "gradient_mint": colors = (CIColor(red: 0.63, green: 0.87, blue: 0.76), CIColor(red: 0.35, green: 0.59, blue: 0.76))
            case "gradient_lavender": colors = (CIColor(red: 0.75, green: 0.68, blue: 0.95), CIColor(red: 0.97, green: 0.77, blue: 0.85))
            default: colors = nil
            }
            if let colors {
                return CIFilter(name: "CILinearGradient", parameters: [
                    "inputPoint0": CIVector(x: bounds.minX, y: bounds.minY),
                    "inputPoint1": CIVector(x: bounds.maxX, y: bounds.maxY),
                    "inputColor0": colors.0, "inputColor1": colors.1
                ])?.outputImage?.cropped(to: bounds) ?? black
            }
            switch legacy {
            case "blur": return filled(source).clampedToExtent().applyingGaussianBlur(sigma: bounds.width / 40).cropped(to: bounds)
            case "cream": return CIImage(color: CIColor(red: 1, green: 0.94, blue: 0.79)).cropped(to: bounds)
            case "blue": return CIImage(color: CIColor(red: 0.28, green: 0.45, blue: 0.74)).cropped(to: bounds)
            case "pink": return CIImage(color: CIColor(red: 0.94, green: 0.68, blue: 0.74)).cropped(to: bounds)
            default: break
            }
        }
        switch style {
        case .solid(let hex):
            return CIImage(color: color(hex)).cropped(to: bounds)
        case .image:
            return photo.map(filled) ?? black
        case .blur(let strength):
            return filled(source).clampedToExtent()
                .applyingGaussianBlur(sigma: min(bounds.width,bounds.height) * 0.065 * strength)
                .cropped(to: bounds)
        case .gradient(let a, let b, let angle):
            // 0도 = 왼쪽에서 오른쪽, 90도 = 위에서 아래.
            let radians = angle * .pi / 180
            let dx = CGFloat(cos(radians)), dy = -CGFloat(sin(radians))
            let half = (abs(dx) * bounds.width + abs(dy) * bounds.height) / 2
            return CIFilter(name: "CILinearGradient", parameters: [
                "inputPoint0": CIVector(x: bounds.midX - dx * half, y: bounds.midY - dy * half),
                "inputPoint1": CIVector(x: bounds.midX + dx * half, y: bounds.midY + dy * half),
                "inputColor0": color(a), "inputColor1": color(b)
            ])?.outputImage?.cropped(to: bounds) ?? black
        case .pattern(let id):
            guard let item = CanvasBackdrop.patterns.first(where: { $0.0 == id }) else { return black }
            let a = color(item.2), b = color(item.3)
            let step = max(8, min(bounds.width,bounds.height) / 18)
            let base = CIImage(color: a).cropped(to: bounds)
            if id == "checker" || id == "stripes" {
                let name = id == "checker" ? "CICheckerboardGenerator" : "CIStripesGenerator"
                let params: [String: Any] = ["inputColor0": a, "inputColor1": b,
                    "inputWidth": step / 2, "inputSharpness": 1.0, "inputCenter": CIVector(x: 0,y: 0)]
                if let result = CIFilter(name: name, parameters: params)?.outputImage {
                    return (id == "stripes" ? result.transformed(by: CGAffineTransform(rotationAngle: .pi / 4)) : result).cropped(to: bounds)
                }
                return base
            }
            let tile = CGRect(x: 0, y: 0, width: step, height: step)
            var image = CIImage(color: a).cropped(to: tile)
            if id == "dots" {
                let dot = CIFilter(name: "CIRadialGradient", parameters: [
                    "inputCenter": CIVector(x: step / 2, y: step / 2), "inputRadius0": step * 0.15,
                    "inputRadius1": step * 0.16, "inputColor0": b, "inputColor1": a
                ])?.outputImage?.cropped(to: tile)
                if let dot { image = dot }
            } else if id == "paper" {
                // 고정된 저대비 선과 점으로 압축이 잘 되는 종이 질감을 만듭니다.
                for index in 0..<7 {
                    let x = step * CGFloat((index * 7 + 3) % 11) / 11
                    let y = step * CGFloat(index + 1) / 8
                    let speck = CIImage(color: b).cropped(to: CGRect(x: x, y: y, width: max(0.6,step / 14), height: max(0.5,step / 50)))
                    image = speck.composited(over: image).cropped(to: tile)
                }
            } else {
                let width = max(1, step / 22)
                image = CIImage(color: b).cropped(to: CGRect(x: 0,y: 0,width: step,height: width)).composited(over: image)
                image = CIImage(color: b).cropped(to: CGRect(x: 0,y: 0,width: width,height: step)).composited(over: image).cropped(to: tile)
            }
            return image.applyingFilter("CIAffineTile").cropped(to: bounds)
        }
    }
}

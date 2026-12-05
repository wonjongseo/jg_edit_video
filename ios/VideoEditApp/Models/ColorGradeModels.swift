import Foundation
import CoreMedia
import AVFoundation

enum CubeLUTError: LocalizedError {
    case invalidFormat
    var errorDescription: String? { AppString.selectAValid3dCubeLutFileTheDefaultInputRange01IsSupported.localized }
}

struct HSLBand: Codable, Equatable {
    var hue: Double = 0
    var saturation: Double = 0
    var lightness: Double = 0
}

struct HSLAdjustments: Codable, Equatable {
    var bands = Array(repeating: HSLBand(), count: 6)

    func cube(dimension: Int = 32) -> Data {
        var result: [Float] = []
        result.reserveCapacity(dimension * dimension * dimension * 4)
        for b in 0..<dimension { for g in 0..<dimension { for r in 0..<dimension {
            let red = Double(r) / Double(dimension - 1), green = Double(g) / Double(dimension - 1), blue = Double(b) / Double(dimension - 1)
            let high = max(red, green, blue), low = min(red, green, blue), delta = high - low
            var hue = 0.0
            let light = (high + low) / 2
            var saturation = delta == 0 ? 0 : delta / (1 - abs(2 * light - 1))
            if delta > 0 {
                if high == red { hue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6) }
                else if high == green { hue = (blue - red) / delta + 2 }
                else { hue = (red - green) / delta + 4 }
                hue = (hue / 6 + 1).truncatingRemainder(dividingBy: 1)
            }
            var dh = 0.0, ds = 0.0, dl = 0.0
            if bands.count == 6 {
                for i in 0..<6 {
                    let distance = abs(hue * 6 - Double(i))
                    let weight = max(0, 1 - min(distance, 6 - distance))
                    let band = bands[i]
                    dh += (band.hue.isFinite ? band.hue : 0) * weight
                    ds += (band.saturation.isFinite ? band.saturation : 0) * weight
                    dl += (band.lightness.isFinite ? band.lightness : 0) * weight
                }
            }
            hue = (hue + dh / 12 + 1).truncatingRemainder(dividingBy: 1)
            saturation = min(1, max(0, saturation * (1 + ds)))
            let l = min(1, max(0, light + dl * 0.5))
            let chroma = (1 - abs(2 * l - 1)) * saturation
            let x = chroma * (1 - abs((hue * 6).truncatingRemainder(dividingBy: 2) - 1))
            let tuple: (Double, Double, Double)
            switch Int(hue * 6) {
            case 0: tuple = (chroma, x, 0)
            case 1: tuple = (x, chroma, 0)
            case 2: tuple = (0, chroma, x)
            case 3: tuple = (0, x, chroma)
            case 4: tuple = (x, 0, chroma)
            default: tuple = (chroma, 0, x)
            }
            let offset = l - chroma / 2
            result.append(contentsOf: [Float(tuple.0 + offset), Float(tuple.1 + offset), Float(tuple.2 + offset), 1])
        } } }
        return result.withUnsafeBytes { Data($0) }
    }
}

struct RGBCurves: Codable, Equatable {
    var master: [Double]? = nil // 이전 프로젝트는 마스터 곡선이 없으면 항등함수입니다.
    var red = [0.0, 0.25, 0.5, 0.75, 1.0]
    var green = [0.0, 0.25, 0.5, 0.75, 1.0]
    var blue = [0.0, 0.25, 0.5, 0.75, 1.0]

    private static func value(_ x: Double, points: [Double]) -> Float {
        guard points.count == 5, points.allSatisfy(\.isFinite) else { return Float(x) }
        let position = min(1, max(0, x)) * 4
        let index = min(3, Int(position))
        let fraction = position - Double(index)
        return Float(min(1, max(0, points[index] * (1 - fraction) + points[index + 1] * fraction)))
    }

    private static func masterValue(_ x: Double, points: [Double]?) -> Double {
        guard let points else { return x }
        return Double(value(x, points: points))
    }

    func cube(dimension: Int = 32) -> Data {
        var values: [Float] = []
        values.reserveCapacity(dimension * dimension * dimension * 4)
        for b in 0..<dimension { for g in 0..<dimension { for r in 0..<dimension {
            values.append(Self.value(Self.masterValue(Double(r) / Double(dimension - 1), points: master), points: red))
            values.append(Self.value(Self.masterValue(Double(g) / Double(dimension - 1), points: master), points: green))
            values.append(Self.value(Self.masterValue(Double(b) / Double(dimension - 1), points: master), points: blue))
            values.append(1)
        } } }
        return values.withUnsafeBytes { Data($0) }
    }
}

struct CubeLUT {
    let dimension: Int
    let data: Data

    static func parse(_ data: Data) throws -> CubeLUT {
        guard let content = String(data: data, encoding: .utf8) else { throw CubeLUTError.invalidFormat }
        var dimension: Int?
        var values: [Float] = []
        for line in content.components(separatedBy: .newlines) {
            let clean = line.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            let parts = clean.split(whereSeparator: { $0.isWhitespace })
            guard let first = parts.first else { continue }
            if first == "TITLE" { continue }
            if first == "LUT_3D_SIZE" {
                guard parts.count == 2, let size = Int(parts[1]), (2...64).contains(size), dimension == nil else { throw CubeLUTError.invalidFormat }
                dimension = size
                continue
            }
            if first == "DOMAIN_MIN" || first == "DOMAIN_MAX" {
                let expected: Float = first == "DOMAIN_MIN" ? 0 : 1
                guard parts.count == 4, parts.dropFirst().allSatisfy({ Float($0) == expected }) else { throw CubeLUTError.invalidFormat }
                continue
            }
            guard let size = dimension, parts.count == 3,
                  let r = Float(parts[0]), let g = Float(parts[1]), let b = Float(parts[2]),
                  r.isFinite, g.isFinite, b.isFinite, values.count < size * size * size * 4 else { throw CubeLUTError.invalidFormat }
            values.append(contentsOf: [r, g, b, 1])
        }
        guard let size = dimension, values.count == size * size * size * 4 else { throw CubeLUTError.invalidFormat }
        return CubeLUT(dimension: size, data: values.withUnsafeBytes { Data($0) })
    }
}

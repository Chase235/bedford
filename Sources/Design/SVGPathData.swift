import CoreGraphics

public enum SVGPathError: Error, Equatable {
    /// A command this reader does not draw: relative ones, arcs and quadratics.
    case unsupportedCommand(Character)
    case missingNumbers(Character)
    case noStart
    case notANumber(String)
}

/// The path data of an SVG `d` attribute as far as the wordmark, the pieces and the icons use it: absolute M, L, H, V, C and Z.
public enum SVGPathData {
    public enum Element: Equatable, Sendable {
        case move(CGPoint)
        case line(CGPoint)
        case curve(CGPoint, CGPoint, CGPoint)
        case close
    }

    public static func parse(_ data: String) throws(SVGPathError) -> [Element] {
        let tokens = try tokenize(data)
        var elements: [Element] = []
        var index = 0
        var current = CGPoint.zero, start = CGPoint.zero
        var command: Character?
        func number() throws(SVGPathError) -> CGFloat {
            guard index < tokens.count, case .number(let value) = tokens[index] else { throw .missingNumbers(command ?? " ") }
            index += 1
            return value
        }
        func point() throws(SVGPathError) -> CGPoint {
            let x = try number(), y = try number()
            return CGPoint(x: x, y: y)
        }
        while index < tokens.count {
            if case .command(let letter) = tokens[index] {
                command = letter
                index += 1
            }
            guard let letter = command else { throw .noStart }
            if elements.isEmpty, letter != "M" { throw .noStart }
            switch letter {
            case "M":
                current = try point()
                start = current
                elements.append(.move(current))
                command = "L"
            case "L":
                current = try point()
                elements.append(.line(current))
            case "H":
                current.x = try number()
                elements.append(.line(current))
            case "V":
                current.y = try number()
                elements.append(.line(current))
            case "C":
                let first = try point(), second = try point(), end = try point()
                current = end
                elements.append(.curve(first, second, end))
            case "Z":
                elements.append(.close)
                current = start
                if index < tokens.count, case .number = tokens[index] { throw .missingNumbers(letter) }
            default:
                throw .unsupportedCommand(letter)
            }
        }
        return elements
    }

    public static func path(_ elements: [Element]) -> CGMutablePath {
        let path = CGMutablePath()
        for element in elements {
            switch element {
            case .move(let point): path.move(to: point)
            case .line(let point): path.addLine(to: point)
            case .curve(let first, let second, let end): path.addCurve(to: end, control1: first, control2: second)
            case .close: path.closeSubpath()
            }
        }
        return path
    }

    private enum Token: Equatable {
        case command(Character)
        case number(CGFloat)
    }

    private static func tokenize(_ data: String) throws(SVGPathError) -> [Token] {
        var tokens: [Token] = []
        let scalars = Array(data.unicodeScalars)
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            if c == " " || c == "," || c == "\n" || c == "\t" || c == "\r" {
                i += 1
            } else if ("a"..."z").contains(c) || ("A"..."Z").contains(c) {
                tokens.append(.command(Character(c)))
                i += 1
            } else {
                var text = String.UnicodeScalarView()
                if c == "-" || c == "+" {
                    text.append(c)
                    i += 1
                }
                var seenPoint = false
                while i < scalars.count {
                    let d = scalars[i]
                    if ("0"..."9").contains(d) {
                        text.append(d)
                    } else if d == ".", !seenPoint {
                        seenPoint = true
                        text.append(d)
                    } else {
                        break
                    }
                    i += 1
                }
                let word = String(text)
                guard let value = Double(word) else { throw .notANumber(word) }
                tokens.append(.number(CGFloat(value)))
            }
        }
        return tokens
    }
}

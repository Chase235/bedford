import Design
import QuartzCore

/// The word bedford (spec/03 "The wordmark"), drawn as one vector shape from the seven paths of
/// `Resources/bedford-wordmark.svg`, so it is crisp at every scale. Its bounds are the drawing's. It fills in the
/// `text` of the palette it is given, recolors at once and never animates.
final class WordmarkLayer: CAShapeLayer {
    var appearance: Appearance = .graphite {
        didSet { if appearance != oldValue { fillColor = appearance.colors.text.cgColor() } }
    }

    /// The `d` attribute of each path in the source drawing, as the file writes them.
    static let pathData = [
        "M4.55881 21.6185H0L3.92803 0.401404H8.68754L7.48333 6.96723C8.88824 5.70568 10.5512 5.16091 12.4149 5.16091C16.1422 5.16091 18.8947 7.77004 18.8947 11.6121C18.8947 17.4611 14.4219 22.1633 9.06027 22.1633C7.22528 22.1633 5.41896 21.3318 4.93154 19.9269H4.8742L4.55881 21.6185ZM9.17496 17.7191C11.6981 17.7191 13.9918 15.4254 13.9918 12.8736C13.9918 10.9526 12.6729 9.60504 10.7519 9.60504C8.25746 9.60504 5.9924 11.9274 5.9924 14.4792C5.9924 16.4289 7.25395 17.7191 9.17496 17.7191Z",
        "M35.7066 15.11H23.7792V15.2534C23.7792 17.031 25.0981 18.1205 26.9617 18.1205C28.3093 18.1205 29.2268 17.5758 30.1156 16.6296H34.9898C32.7821 20.1849 29.5135 22.1346 26.2163 22.1346C22.2883 22.1346 19.1917 19.2674 19.1917 15.2534C19.1917 9.86308 24.2666 5.16091 29.2555 5.16091C33.4129 5.16091 36.2227 8.05676 36.2227 12.0995C36.2227 13.1317 36.0507 14.1638 35.7066 15.11ZM24.4386 11.8988H31.6639C31.5779 10.1785 30.259 9.17496 28.51 9.17496C26.761 9.17496 25.1268 10.2645 24.4386 11.8988Z",
        "M52.6942 21.6185H48.1641L48.4794 19.8982H48.4221C47.2466 21.3891 45.4402 22.1346 43.2612 22.1346C39.3045 22.1346 36.6667 19.5255 36.6667 15.4827C36.6667 9.71972 41.2542 5.16091 46.3004 5.16091C48.0494 5.16091 49.5116 5.677 50.6298 7.05325L51.8627 0.401404H56.6222L52.6942 21.6185ZM49.741 12.8449C49.741 10.8953 48.4221 9.60504 46.3864 9.60504C43.8346 9.60504 41.5409 11.8128 41.5409 14.4792C41.5409 16.4002 42.8598 17.6905 44.8381 17.6905C47.5046 17.6905 49.741 15.3967 49.741 12.8449Z",
        "M59.9264 21.6185H55.1669L57.4606 9.31832H55.683L56.3424 5.70568H58.1201L58.2635 4.93154C58.9229 1.37624 61.2167 0 65.4027 0H65.9475L65.288 3.58397C63.5677 3.58397 63.023 4.07139 62.8796 5.70568H64.8866L64.2272 9.31832H62.2202L59.9264 21.6185Z",
        "M80.7585 12.0708C80.7585 17.4898 75.9129 22.1059 70.4653 22.1059C66.1932 22.1059 63.2974 19.4394 63.2974 15.2247C63.2974 12.8163 64.4156 10.1498 66.3652 8.20012C68.3436 6.25044 70.9527 5.18959 73.5905 5.18959C77.8626 5.18959 80.7585 7.88473 80.7585 12.0708ZM71.2968 17.6618C73.8199 17.6618 75.9129 15.2247 75.9129 12.8449C75.9129 11.01 74.594 9.63371 72.7304 9.63371C70.3506 9.63371 68.1429 11.9848 68.1429 14.4506C68.1429 16.2856 69.4618 17.6618 71.2968 17.6618Z",
        "M85.4037 21.6185H80.6442L83.5974 5.70568H88.0702L87.7548 7.39731H87.8122C88.9304 5.82036 90.2779 5.16091 92.1989 5.16091L91.3101 9.9491C88.1275 10.0064 87.2961 11.4114 87.038 12.8449L85.4037 21.6185Z",
        "M106.29 21.6185H101.76L102.075 19.8982H102.018C100.843 21.3891 99.0363 22.1346 96.8572 22.1346C92.9005 22.1346 90.2627 19.5255 90.2627 15.4827C90.2627 9.71972 94.8502 5.16091 99.8964 5.16091C101.645 5.16091 103.108 5.677 104.226 7.05325L105.459 0.401404H110.218L106.29 21.6185ZM103.337 12.8449C103.337 10.8953 102.018 9.60504 99.9824 9.60504C97.4306 9.60504 95.1369 11.8128 95.1369 14.4792C95.1369 16.4002 96.4558 17.6905 98.4341 17.6905C101.101 17.6905 103.337 15.3967 103.337 12.8449Z",
    ]

    private static let drawing: [[SVGPathData.Element]] = pathData.map { (try? SVGPathData.parse($0)) ?? [] }

    private static func outline() -> CGMutablePath {
        let path = CGMutablePath()
        for elements in drawing { path.addPath(SVGPathData.path(elements)) }
        return path
    }

    private var upright: Bool?

    override init() {
        super.init()
        let path = Self.outline()
        let box = path.boundingBoxOfPath
        bounds = CGRect(x: 0, y: 0, width: box.maxX, height: box.maxY)
        fillRule = .nonZero
        fillColor = appearance.colors.text.cgColor()
        self.path = path
        setNeedsLayout()
    }

    override init(layer: Any) {
        appearance = (layer as? WordmarkLayer)?.appearance ?? .graphite
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func action(forKey event: String) -> (any CAAction)? { NSNull() }

    /// The drawing runs top down, so a tree that is not flipped turns it over to stand upright.
    override func layoutSublayers() {
        super.layoutSublayers()
        let down = contentsAreFlipped()
        guard upright != down else { return }
        upright = down
        var turn = down ? CGAffineTransform.identity : CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: bounds.height)
        path = Self.outline().copy(using: &turn)
    }
}

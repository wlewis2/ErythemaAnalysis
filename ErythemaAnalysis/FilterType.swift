import SwiftUI

enum FilterType: String, CaseIterable {
    case original
    case directRed

    var displayName: String {
        switch self {
        case .original:
            return "Original"
        case .directRed:
            return "Erythema (Direct Red)"
        }
    }

    var shortName: String {
        switch self {
        case .original:
            return "Original"
        case .directRed:
            return "Erythema"
        }
    }

    var previewColor: Color {
        switch self {
        case .original:
            return Color(red: 0.5, green: 0.5, blue: 0.5)
        case .directRed:
            return Color(red: 0.8, green: 0.5, blue: 0.5)
        }
    }

    var shaderFunctionName: String {
        switch self {
        case .original:
            return "passthrough"
        case .directRed:
            return "directRedTransform"
        }
    }
}

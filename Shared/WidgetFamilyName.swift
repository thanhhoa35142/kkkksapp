import WidgetKit

extension WidgetFamily {
    /// Stable analytics name, the same in the app and the widget.
    var analyticsName: String {
        switch self {
        case .systemSmall: return "systemSmall"
        case .systemMedium: return "systemMedium"
        case .systemLarge: return "systemLarge"
        case .systemExtraLarge: return "systemExtraLarge"
        #if os(iOS)
        case .accessoryCircular: return "accessoryCircular"
        case .accessoryRectangular: return "accessoryRectangular"
        case .accessoryInline: return "accessoryInline"
        #endif
        @unknown default: return "other"
        }
    }
}

import SwiftUI
import UIKit

public struct ModernIslamicTimePickerCard: View {
    @Binding public var hour12: Int
    @Binding public var minute: Int
    @Binding public var isAm: Bool

    private let posixLocale = Locale(identifier: "en_US_POSIX")
    private let hours = Array(1...12)
    private let minutes = Array(0...59)
    private let periods = [true, false]

    public init(hour12: Binding<Int>, minute: Binding<Int>, isAm: Binding<Bool>) {
        self._hour12 = hour12
        self._minute = minute
        self._isAm = isAm
    }

    public var body: some View {
        let hour24 = AlarmUiFormatters.toHour24(hour12: hour12, isAm: isAm)
        let timeBadge: String = {
            if (0...2).contains(hour24) || hour24 >= 22 { return "🌙 ثلث الليل الآخر (قيام الليل)" }
            if (3...6).contains(hour24) { return "🌅 وقت السحر وصلاة الفجر" }
            if (7...11).contains(hour24) { return "☀️ صباحاً" }
            if (12...16).contains(hour24) { return "☀️ ظهراً ومساءً" }
            return "🌆 مساءً"
        }()

        VStack(spacing: 12) {
            GoldBadgeSurface(cornerRadius: 20) {
                Text(timeBadge)
                    .font(QuranTypography.cairo(12, weight: .semibold))
                    .foregroundColor(QuranColors.goldBadgeText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }

            // Outer row stays RTL; only numeric digits container (hour : minute) is forced LTR
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    CairoWheelPicker(
                        items: hours,
                        selection: $hour12,
                        height: 132,
                        fontSize: 24,
                        fontWeight: .bold,
                        rowHeight: 38,
                        accessibilityIdentifier: "hour_wheel_picker"
                    ) { h in
                        String(format: "%02d", locale: posixLocale, h)
                    }

                    Text(":")
                        .font(QuranTypography.cairo(28, weight: .bold))
                        .foregroundColor(QuranColors.ctaBg)

                    CairoWheelPicker(
                        items: minutes,
                        selection: $minute,
                        height: 132,
                        fontSize: 24,
                        fontWeight: .bold,
                        rowHeight: 38,
                        accessibilityIdentifier: "minute_wheel_picker"
                    ) { m in
                        String(format: "%02d", locale: posixLocale, m)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity)

                CairoWheelPicker(
                    items: periods,
                    selection: $isAm,
                    height: 132,
                    fontSize: 19,
                    fontWeight: .bold,
                    rowHeight: 38,
                    accessibilityIdentifier: "ampm_wheel_picker"
                ) { $0 ? "ص" : "م" }
                .frame(width: 72)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(QuranColors.bgElevated)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(QuranColors.bgCard)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(QuranColors.borderSubtle, lineWidth: 1)
        )
    }
}

/// Reusable compact wheel picker rendered with genuine Cairo UIFont rows inside UIPickerView.
public struct QuranWheelPicker<Item: Hashable>: View {
    public let items: [Item]
    @Binding public var selection: Item
    public let height: CGFloat
    public let fontSize: CGFloat
    public let itemLabel: (Item) -> String

    public init(
        items: [Item],
        selection: Binding<Item>,
        height: CGFloat = 128,
        fontSize: CGFloat = 13,
        itemLabel: @escaping (Item) -> String
    ) {
        self.items = items
        self._selection = selection
        self.height = height
        self.fontSize = fontSize
        self.itemLabel = itemLabel
    }

    public var body: some View {
        CairoWheelPicker(
            items: items,
            selection: $selection,
            height: height,
            fontSize: fontSize,
            fontWeight: .semibold,
            rowHeight: 36,
            itemLabel: itemLabel
        )
    }
}

private struct CairoWheelPicker<Item: Hashable>: UIViewRepresentable {
    let items: [Item]
    @Binding var selection: Item
    let height: CGFloat
    let fontSize: CGFloat
    let fontWeight: UIFont.Weight
    let rowHeight: CGFloat
    var accessibilityIdentifier: String? = nil
    let itemLabel: (Item) -> String

    func makeCoordinator() -> Coordinator {
        Coordinator(items: items, selection: $selection, fontSize: fontSize, fontWeight: fontWeight, rowHeight: rowHeight, itemLabel: itemLabel)
    }

    func makeUIView(context: Context) -> UIPickerView {
        let picker = UIPickerView()
        picker.dataSource = context.coordinator
        picker.delegate = context.coordinator
        picker.backgroundColor = .clear
        picker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if let accessibilityIdentifier {
            picker.accessibilityIdentifier = accessibilityIdentifier
        }
        if let index = items.firstIndex(of: selection) {
            picker.selectRow(index, inComponent: 0, animated: false)
        }
        return picker
    }

    func updateUIView(_ pickerView: UIPickerView, context: Context) {
        let itemsChanged = context.coordinator.items != items
        context.coordinator.items = items
        context.coordinator.selection = $selection
        context.coordinator.fontSize = fontSize
        context.coordinator.fontWeight = fontWeight
        context.coordinator.rowHeight = rowHeight
        context.coordinator.itemLabel = itemLabel

        if itemsChanged {
            pickerView.reloadAllComponents()
        }
        if let index = items.firstIndex(of: selection),
           pickerView.selectedRow(inComponent: 0) != index {
            pickerView.selectRow(index, inComponent: 0, animated: false)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPickerView, context: Context) -> CGSize {
        CGSize(width: proposal.width ?? uiView.intrinsicContentSize.width, height: height)
    }

    final class Coordinator: NSObject, UIPickerViewDataSource, UIPickerViewDelegate {
        var items: [Item]
        var selection: Binding<Item>
        var fontSize: CGFloat
        var fontWeight: UIFont.Weight
        var rowHeight: CGFloat
        var itemLabel: (Item) -> String

        init(
            items: [Item],
            selection: Binding<Item>,
            fontSize: CGFloat,
            fontWeight: UIFont.Weight,
            rowHeight: CGFloat,
            itemLabel: @escaping (Item) -> String
        ) {
            self.items = items
            self.selection = selection
            self.fontSize = fontSize
            self.fontWeight = fontWeight
            self.rowHeight = rowHeight
            self.itemLabel = itemLabel
        }

        func numberOfComponents(in pickerView: UIPickerView) -> Int {
            1
        }

        func pickerView(_ pickerView: UIPickerView, numberOfRowsInComponent component: Int) -> Int {
            items.count
        }

        func pickerView(_ pickerView: UIPickerView, rowHeightForComponent component: Int) -> CGFloat {
            rowHeight
        }

        func pickerView(_ pickerView: UIPickerView, viewForRow row: Int, forComponent component: Int, reusing view: UIView?) -> UIView {
            let label = (view as? UILabel) ?? UILabel()
            let availableWidth = max(pickerView.bounds.width - 16, 48)
            label.frame = CGRect(x: 0, y: 0, width: availableWidth, height: rowHeight)
            label.text = items.indices.contains(row) ? itemLabel(items[row]) : ""
            label.font = QuranTypography.uiFont(size: fontSize, weight: fontWeight)
            label.textColor = UIColor(QuranColors.textPrimary)
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.78
            label.lineBreakMode = .byTruncatingTail
            return label
        }

        func pickerView(_ pickerView: UIPickerView, didSelectRow row: Int, inComponent component: Int) {
            guard items.indices.contains(row) else { return }
            let picked = items[row]
            if selection.wrappedValue != picked {
                selection.wrappedValue = picked
            }
        }
    }
}

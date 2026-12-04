import BiliApplication
import BiliUI
import SwiftUI

/// 播放页工具栏的弹幕按钮；持有面板是否打开，弹幕开关与设置归模型。
struct DanmakuControlsView: View {
    let model: DanmakuControlsViewModel
    @State private var showsSettings = false

    var body: some View {
        Button {
            showsSettings.toggle()
        } label: {
            Label(
                VideoDetailFeatureStrings.localized("弹幕"),
                systemImage: model.isEnabled ? "text.bubble.fill" : "text.bubble"
            )
            .labelStyle(.titleAndIcon)
        }
        .accessibilityLabel(VideoDetailFeatureStrings.localized("弹幕设置"))
        .accessibilityValue(
            model.isEnabled
                ? VideoDetailFeatureStrings.localized("已开启")
                : VideoDetailFeatureStrings.localized("已关闭")
        )
        .help(VideoDetailFeatureStrings.localized("弹幕设置"))
        .popover(isPresented: $showsSettings, arrowEdge: .bottom) {
            DanmakuSettingsPopover(model: model)
        }
    }
}

/// 播放页工具栏的发送弹幕按钮：呼出播放器上的输入胶囊，与回车、播放器动作菜单同一入口（`DanmakuComposerModel.present`）。
///
/// 不随登录状态禁用：门槛不是可观察状态，按下时由胶囊核对，未登录时在播放器顶部提示。
struct DanmakuPostButton: View {
    let composer: DanmakuComposerModel

    var body: some View {
        Button {
            composer.present()
        } label: {
            Label(VideoDetailFeatureStrings.localized("发弹幕"), systemImage: "plus.bubble")
        }
        .help(VideoDetailFeatureStrings.localized("在当前播放位置发一条弹幕（回车）"))
    }
}

/// 播放器的弹幕设置面板；只呈现可用性和当前档位，偏好与保存归模型。
struct DanmakuSettingsPopover: View {
    let model: DanmakuControlsViewModel

    private static let width: CGFloat = 320
    private static let inset: CGFloat = 14
    private static let sectionSpacing: CGFloat = 10
    private static let rowSpacing: CGFloat = 6
    private static let controlSpacing: CGFloat = 10
    private static let opacitySliderMinimumWidth: CGFloat = 88
    private static let opacityStep = 0.05

    var body: some View {
        VStack(alignment: .leading, spacing: Self.sectionSpacing) {
            powerSettings
            Divider()

            VStack(alignment: .leading, spacing: Self.sectionSpacing) {
                modeSettings
                Divider()

                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    areaSettings
                    densitySettings
                }
                Divider()

                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    opacitySettings
                    speedSettings
                }
                Divider()

                mergeSettings
            }
            .disabled(!model.isEnabled)
        }
        .padding(Self.inset)
        .frame(width: Self.width)
    }

    private var powerSettings: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Toggle(isOn: Binding(get: { model.isEnabled }, set: model.setEnabled)) {
                Text(text("弹幕"))
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)

            if !model.isEnabled {
                explanation("开启弹幕后可调整设置")
            }
        }
    }

    private var modeSettings: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Text(text("显示类型"))
                .font(.callout.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: Self.controlSpacing) { modeToggles }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: Self.rowSpacing) { modeToggles }
            }

            if model.isEnabled && !model.hasMultipleVisibleModes {
                explanation("至少保留一种显示类型")
            }
        }
    }

    private var modeToggles: some View {
        ForEach(DanmakuControlsViewModel.DisplayMode.allCases, id: \.self) { mode in
            let label: String.LocalizationValue =
                switch mode {
                case .scrolling: "滚动"
                case .top: "顶部"
                case .bottom: "底部"
                }
            let canChange = model.canChangeVisibility(of: mode)
            Toggle(
                text(label),
                isOn: Binding(
                    get: { model.isVisible(mode) },
                    set: { model.setVisible($0, for: mode) }
                )
            )
            .toggleStyle(.checkbox)
            .disabled(!canChange)
            .accessibilityHint(model.isEnabled && !canChange ? text("至少保留一种显示类型") : "")
        }
    }

    private var areaSettings: some View {
        choicePicker(
            "显示区域",
            selection: Binding(get: { model.displayArea }, set: model.setDisplayArea),
            options: DanmakuDisplayArea.allCases,
            displayName: \.displayName
        )
    }

    private var densitySettings: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            choicePicker(
                "同屏密度",
                selection: Binding(get: { model.density }, set: model.setDensity),
                options: DanmakuDensity.allCases,
                displayName: \.displayName
            )
            .disabled(!model.canAdjustDensity)

            if model.isEnabled && !model.canAdjustDensity {
                explanation("同屏密度仅在显示区域为 100% 时生效")
            }
        }
    }

    private var opacitySettings: some View {
        let title = text("透明度")
        let currentValue = danmakuPercentText(model.opacity.value)
        return LabeledContent {
            HStack(spacing: Self.controlSpacing) {
                Slider(
                    value: Binding(get: { model.opacity.value }, set: model.setOpacity),
                    in: DanmakuOpacity.allowedRange,
                    step: Self.opacityStep
                ) {
                    Text(title)
                }
                .labelsHidden()
                .frame(minWidth: Self.opacitySliderMinimumWidth)
                .accessibilityValue(currentValue)

                Text(currentValue)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
        } label: {
            Text(title)
                .accessibilityHidden(true)
        }
    }

    private var speedSettings: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            choicePicker(
                "滚动速度",
                selection: Binding(get: { model.speedLevel }, set: model.setSpeedLevel),
                options: DanmakuSpeedLevel.allCases,
                displayName: \.displayName
            )
            .disabled(!model.isVisible(.scrolling))

            if model.isEnabled && !model.isVisible(.scrolling) {
                explanation("开启滚动弹幕后可调整速度")
            }
        }
    }

    private var mergeSettings: some View {
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            Toggle(
                text("合并重复弹幕"),
                isOn: Binding(get: { model.mergesDuplicates }, set: model.setMergesDuplicates)
            )
            .toggleStyle(.checkbox)

            explanation("4 秒内内容相同的弹幕只显示一条，并在末尾标出条数")
        }
    }

    private func choicePicker<Option: Hashable>(
        _ label: String.LocalizationValue,
        selection: Binding<Option>,
        options: [Option],
        displayName: KeyPath<Option, String>
    ) -> some View {
        let title = text(label)
        return HStack(spacing: Self.controlSpacing) {
            Text(title)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Picker(title, selection: selection) {
                ForEach(options, id: \.self) { option in
                    Text(option[keyPath: displayName]).tag(option)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
    }

    private func explanation(_ label: String.LocalizationValue) -> some View {
        Text(text(label))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func text(_ label: String.LocalizationValue) -> String {
        VideoDetailFeatureStrings.localized(label)
    }
}

extension DanmakuSpeedLevel {
    fileprivate var displayName: String {
        switch self {
        case .one:
            VideoDetailFeatureStrings.localized("极慢")
        case .two:
            VideoDetailFeatureStrings.localized("较慢")
        case .three:
            VideoDetailFeatureStrings.localized("适中")
        case .four:
            VideoDetailFeatureStrings.localized("较快")
        case .five:
            VideoDetailFeatureStrings.localized("极快")
        }
    }
}

extension DanmakuDisplayArea {
    fileprivate var displayName: String {
        danmakuPercentText(Double(rawValue) / 100)
    }
}

/// 弹幕面板里百分比（显示区域与透明度）的唯一写法。
///
/// locale 取与文案同语言的 `InterfaceLocale`；`Text(_:format:)` 会改用环境 `locale`，即系统 locale，所以先格式化成
/// 字符串。
private func danmakuPercentText(_ fraction: Double) -> String {
    fraction.formatted(.percent.precision(.fractionLength(0)).locale(InterfaceLocale.current))
}

extension DanmakuDensity {
    fileprivate var displayName: String {
        switch self {
        case .normal:
            VideoDetailFeatureStrings.localized("正常")
        case .increased:
            VideoDetailFeatureStrings.localized("较多")
        case .overlapping:
            VideoDetailFeatureStrings.localized("重叠")
        }
    }
}

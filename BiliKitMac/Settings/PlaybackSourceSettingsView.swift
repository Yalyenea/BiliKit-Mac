import BiliApplication
import BiliPlayback
import Foundation
import SwiftUI

/// 通用与线路测速两个设置标签；偏好、运行状态与最近一次完成的结果归 `AppSettingsModel`。
///
/// 只在整个窗口消失时调用 `closeSettings()`，两个标签之间切换时测速继续运行。
struct PlaybackSourceSettingsView: View {
    private static let experimentalRouteCount = BilivideoRoute.allCases.count
    private static let minimumWidth: CGFloat = 560
    private static let minimumHeight: CGFloat = 520
    private static let resultColumnSpacing: CGFloat = 16
    private static let resultRowSpacing: CGFloat = 8
    private static let detailLineSpacing: CGFloat = 3

    @Environment(\.locale) private var locale
    @Bindable var model: AppSettingsModel

    var body: some View {
        TabView {
            Tab("通用", systemImage: "gearshape") {
                generalSettings
            }
            Tab("线路测速", systemImage: "speedometer") {
                benchmarkSettings
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: Self.minimumWidth, minHeight: Self.minimumHeight)
        .onDisappear { model.closeSettings() }
    }

    private var generalSettings: some View {
        Form {
            Section {
                AppNavigationPlacementPicker()
                    .pickerStyle(.segmented)
            }
            Section("播放") {
                Toggle(isOn: $model.hdrVideoEnabled) {
                    Text("HDR 视频")
                    settingsNote(
                        "窗口所在的屏幕能显示 HDR 时，有 HDR 真彩或杜比视界的视频以 HDR 播放。低电量模式或使用蜂窝数据、个人热点等受限网络时不使用 HDR。"
                    )
                }

                Toggle(isOn: $model.losslessAudioEnabled) {
                    Text("无损音频")
                    settingsNote(
                        "有 Hi-Res 无损音频的视频在网速足够时播放无损版本，流量明显增加。杜比音频由系统按输出设备自动选择。"
                    )
                }
            }

            Section("播放线路") {
                Picker("新播放优先线路", selection: selection) {
                    ForEach(PlaybackSourceSelection.allCases) { item in
                        Text(
                            item.isExperimental
                                ? AppStrings.localized("\(item.displayName)（实验）")
                                : item.displayName
                        )
                        .tag(item)
                    }
                }
                if model.selection.isExperimental {
                    settingsNote(
                        "\(Self.experimentalRouteCount) 条 bilivideo 镜像线路属于实验性能力，可能失效，不保证每个视频都完整可用；不可用时仍回退服务端原始完整候选。"
                    )
                }
            }
            settingsNote("播放选项和线路在下次开始播放时生效。")
        }
    }

    private var benchmarkSettings: some View {
        let results = model.measurements.map { PlaybackRouteResultText($0, locale: locale) }
        let details = results.compactMap(\.details)
        return Form {
            Section {
                Picker("不同样本", selection: benchmarkSampleCount) {
                    ForEach(PlaybackRouteBenchmarkPolicy.supportedSampleCounts, id: \.self) {
                        Text("\($0) 个").tag($0)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(model.state.isRunning)

                Text("流量上限约 \(maximumTrafficMiB) MiB")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                settingsNote(
                    "每个样本依次测试 1 条原始 Akamai 与 \(Self.experimentalRouteCount) 条实验 bilivideo 线路。"
                )
            }

            Section {
                Button(benchmarkButtonTitle) {
                    if model.state.isRunning {
                        model.cancelBenchmark()
                    } else {
                        model.startBenchmark()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.state.isRunning && !model.benchmarkAccess.allowsBenchmark)

                if case .testing(let completed, let total) = model.state {
                    ProgressView(value: Double(completed), total: Double(total)) {
                        Text("正在测试 \(completed) / \(total) 项")
                    }
                } else {
                    Text(statusText).foregroundStyle(.secondary)
                }
            }

            if !results.isEmpty {
                Section {
                    benchmarkResults(results)
                } header: {
                    let title: LocalizedStringKey = model.state == .completed ? "测速结果" : "上次测速结果"
                    Text(title)
                }
            }

            if !details.isEmpty {
                Section {
                    benchmarkDetails(details)
                }
            }

            settingsNote(
                "测速需要登录，Cookie 仅用于 api.bilibili.com 的测速样本详情与 playurl 请求，不会发给媒体线路。结果仅存在于当前设置窗口，不会保存、推荐线路或更改手动选择。"
            )
        }
    }

    private func benchmarkResults(_ results: [PlaybackRouteResultText]) -> some View {
        Grid(
            alignment: .leading,
            horizontalSpacing: Self.resultColumnSpacing,
            verticalSpacing: Self.resultRowSpacing
        ) {
            GridRow {
                resultHeading("线路")
                    .frame(maxWidth: .infinity, alignment: .leading)
                resultHeading("综合吞吐")
                    .gridColumnAlignment(.trailing)
                resultHeading("成功样本")
                    .gridColumnAlignment(.trailing)
            }

            ForEach(results, id: \.target) { result in
                let throughput = result.throughput ?? AppStrings.localized("不可用", locale: locale)
                GridRow {
                    Text(result.target.appDisplayName)
                    Text(throughput)
                        .monospacedDigit()
                        .foregroundStyle(result.throughput == nil ? .secondary : .primary)
                        .accessibilityLabel("综合吞吐")
                        .accessibilityValue(throughput)

                    Text(result.successfulSamples)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("成功样本")
                        .accessibilityValue(result.successfulSamples)
                }
            }
        }
    }

    private func benchmarkDetails(_ details: [PlaybackRouteResultText.Details]) -> some View {
        DisclosureGroup("样本明细") {
            settingsNote("每个样本取最慢片段的吞吐。综合吞吐是成功样本吞吐的调和平均值。")

            ForEach(details, id: \.target) { detail in
                VStack(alignment: .leading, spacing: Self.detailLineSpacing) {
                    Text(detail.target.appDisplayName)
                        .accessibilityAddTraits(.isHeader)
                    Text(detail.summary)
                    if let samples = detail.samples {
                        Text(samples)
                    }
                }
                .font(.footnote)
                .monospacedDigit()
            }
        }
    }

    private func resultHeading(_ label: LocalizedStringKey) -> some View {
        settingsNote(label)
            .accessibilityHidden(true)
    }

    private func settingsNote(_ label: LocalizedStringKey) -> some View {
        Text(label)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private var benchmarkButtonTitle: String {
        if model.state.isRunning { return AppStrings.localized("取消测速") }
        return model.measurements.isEmpty
            ? AppStrings.localized("开始测速")
            : AppStrings.localized("重新测速")
    }

    private var selection: Binding<PlaybackSourceSelection> {
        Binding(get: { model.selection }, set: { model.selection = $0 })
    }

    private var benchmarkSampleCount: Binding<Int> {
        Binding(
            get: { model.benchmarkSampleCount },
            set: { model.setBenchmarkSampleCount($0) }
        )
    }

    private var maximumTrafficMiB: UInt64 {
        let bytes =
            AppSettingsModel.maximumTrafficBytes(repetitions: model.benchmarkSampleCount) ?? 0
        let mebibyte: UInt64 = 1_024 * 1_024
        return (bytes + mebibyte - 1) / mebibyte
    }

    private var statusText: String {
        if model.benchmarkAccess == .resolving {
            return AppStrings.localized("正在确认登录状态…")
        }
        if model.benchmarkAccess == .signedOut {
            return AppStrings.localized("请先在主窗口登录。")
        }
        switch model.state {
        case .notTested:
            return AppStrings.localized("尚未测速。开始后会从不同分区寻找近期、低播放量且足够长的公开视频样本。")
        case .findingSample:
            return AppStrings.localized("正在寻找 \(model.benchmarkSampleCount) 个合格样本…")
        case .testing:
            return AppStrings.localized("正在串行测试…")
        case .completed:
            return AppStrings.localized("测速完成；请根据结果自行选择线路。")
        case .cancelled:
            return AppStrings.localized("测速已取消，线路选择未改变。")
        case .sampleUnavailable:
            return AppStrings.localized("暂时找不到合格样本，请稍后重试。")
        case .authenticationRequired:
            return AppStrings.localized("请先在主窗口登录。")
        case .authenticationInvalid:
            return AppStrings.localized("登录状态已失效，请在主窗口重新登录后再试。")
        case .authenticationUnavailable:
            return AppStrings.localized("无法读取登录状态，请稍后重试。")
        case .restricted:
            return AppStrings.localized("B 站暂时限制了测速请求，请稍后再试。")
        case .networkOrProtocolFailure:
            return AppStrings.localized("网络或服务器响应异常，测速未能完成，请稍后重试。")
        }
    }
}

/// 将单条线路测量格式化给设置结果表与样本明细，原始测量与顺序由模型提供。
struct PlaybackRouteResultText {
    /// 多个样本的统计与匿名数值；明细归对应线路，单个样本无需重复展示综合值。
    struct Details {
        let target: PlaybackRouteTarget
        let summary: String
        let samples: String?
    }

    let target: PlaybackRouteTarget
    let throughput: String?
    let successfulSamples: String
    let details: Details?

    init(_ result: PlaybackRouteMeasurement, locale: Locale) {
        target = result.target
        let throughput = Self.speedText(result.effectiveBitsPerSecond, locale: locale)
        self.throughput = throughput
        let successes = throughput == nil ? 0 : result.successfulRuns
        successfulSamples = AppStrings.localized("\(successes)/\(result.totalRuns)", locale: locale)

        guard result.totalRuns > 1, throughput != nil else {
            details = nil
            return
        }
        let minimum = Self.speedText(result.minimumBitsPerSecond, locale: locale) ?? "—"
        let median = Self.speedText(result.medianBitsPerSecond, locale: locale) ?? "—"
        let samples = result.sampleBitsPerSecond
            .compactMap { Self.speedText($0, locale: locale) }
            .joined(separator: " / ")
        details = Details(
            target: result.target,
            summary: AppStrings.localized("最低 \(minimum) · 中位 \(median)", locale: locale),
            samples: samples.isEmpty ? nil : AppStrings.localized("匿名样本：\(samples)", locale: locale)
        )
    }

    /// 一位小数、按 locale 分组的 Mbps；Foundation 没有数据速率的 `Unit`，单位自己拼。
    private static func speedText(_ bits: Double?, locale: Locale) -> String? {
        guard let bits, bits.isFinite, bits > 0 else { return nil }
        let speed = (bits / 1_000_000).formatted(
            .number.precision(.fractionLength(1)).locale(locale)
        )
        return "\(speed) Mbps"
    }
}

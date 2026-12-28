import Observation
import SwiftUI

extension View {
    /// 页面挂载期间立即交接当前模型值，之后仅在所选值变化时更新。
    ///
    /// 只用于需要跟随模型、不能等下一次屏幕刷新才交接的工作。读取和更新都在主线程完成，
    /// 依赖必须来自同一组窗口模型。SwiftUI 在换模型或卸载页面时取消任务，流结束后迟到通知不再生效。
    @MainActor
    public func observeWhileMounted<Value: Equatable>(
        source: AnyObject,
        read: @escaping @MainActor @Sendable () -> Value,
        update: @escaping @MainActor @Sendable (Value) -> Void
    ) -> some View {
        task(id: ObjectIdentifier(source)) {
            // Observation 在写入前通知。只传递变化信号，回到主线程后再重新取值并登记下一轮。
            let (events, signal) = AsyncStream<Void>.makeStream(
                bufferingPolicy: .bufferingNewest(1)
            )
            defer { signal.finish() }
            signal.yield(())
            var previous: Value?
            for await _ in events {
                guard !Task.isCancelled else { return }
                let value = withObservationTracking {
                    read()
                } onChange: {
                    signal.yield(())
                }
                guard previous != .some(value) else { continue }
                previous = .some(value)
                update(value)
            }
        }
    }
}

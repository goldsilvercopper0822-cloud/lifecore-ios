import SwiftUI

struct CalendarDateAutosave: ViewModifier {
    let range: DateInterval?
    let save: (DateInterval) async -> Void

    @State private var pending: Task<Void, Never>?

    func body(content: Content) -> some View {
        content.onChange(of: range) { _, range in
            pending?.cancel()
            pending = nil
            guard let range else { return }
            pending = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(500)) }
                catch { return }
                guard !Task.isCancelled else { return }
                pending = nil
                await save(range)
            }
        }
    }
}

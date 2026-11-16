import SwiftUI

struct TodayScreen: View {
    @ObservedObject var model: AppModel
    @State private var showConnection = false

    var body: some View {
        TimelineView(.everyMinute) { moment in
            let events = ScheduleItem.today(model.schedule, on: moment.date)
            List {
                Section {
                    if events.isEmpty {
                        Text(model.connected ? "表示できる予定はありません" : "LIFECOREに接続して予定を表示")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(events) { event in
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            Text(event.timeLabel)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.indigo)
                                .frame(minWidth: 42, alignment: .leading)
                            Text(event.title)
                        }
                        .padding(.vertical, 3)
                    }
                } header: {
                    Text(JapanTime.date(moment.date))
                } footer: {
                    Text(model.calendarStatus)
                }
                Section {
                    Button(model.connected ? "接続設定" : "LIFECOREに接続", systemImage: "link") {
                        showConnection = true
                    }
                    if model.connected {
                        Button("予定を更新", systemImage: "arrow.clockwise") {
                            Task { await model.refreshCalendar() }
                        }
                        .disabled(model.connecting)
                    }
                    Link(destination: CalendarConnection.site) {
                        Label("Web版のカレンダーを開く", systemImage: "safari")
                    }
                }
                if model.connecting { ProgressView("予定を取得中") }
            }
        }
        .navigationTitle("今日の予定")
        .refreshable { if model.connected { await model.refreshCalendar() } }
        .sheet(isPresented: $showConnection) {
            CalendarSettings(model: model)
        }
    }
}

private struct CalendarSettings: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: AppModel
    @State private var token = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("LIFECORE APIトークン", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(model.connected ? "トークンを更新" : "接続を確認") {
                        let value = token
                        Task {
                            if await model.refreshCalendar(newToken: value) {
                                token = ""
                                dismiss()
                            }
                        }
                    }
                    .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.connecting)
                } footer: {
                    Text("iPhoneで既存のTailscale接続を有効にし、LIFECOREの認証に使っているトークンを入力してください。予定は読み取り専用です。")
                }
                if model.connecting { ProgressView("接続を確認中") }
                if !model.calendarStatus.isEmpty { Text(model.calendarStatus) }
                if model.connected {
                    Button("接続を解除", role: .destructive) {
                        model.disconnect()
                        dismiss()
                    }
                    .disabled(model.connecting)
                }
            }
            .navigationTitle("LIFECORE接続")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
            }
        }
    }
}


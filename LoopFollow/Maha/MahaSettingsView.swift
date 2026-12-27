// LoopFollow
// MahaSettingsView.swift

import SwiftUI

struct MahaSettingsView: View {
    @ObservedObject private var data = SusuData.shared
    @ObservedObject private var appearance = Storage.shared.appearanceMode

    private var snapshot: SusuSnapshot { data.snapshot }

    var body: some View {
        NavigationStack {
            Form {
                Section("الاتصال") {
                    row("آخر قراءة سكر", snapshot.latest.map { MahaFormat.ago($0.date, now: data.now) } ?? "—")
                    row("آخر تحديث للوب", snapshot.loopDate.map { MahaFormat.ago($0, now: data.now) } ?? "—")
                    row("إعدادات اللوب", snapshot.hasLoopSettings ? "وصلت" : "ما وصلت")
                    NavigationLink("ربط موقع Nightscout") {
                        SettingsRoute.nightscout.destination
                    }
                }

                Section("الشكل") {
                    Picker("المظهر", selection: $appearance.value) {
                        Text("حسب الجوال").tag(AppearanceMode.system)
                        Text("فاتح").tag(AppearanceMode.light)
                        Text("داكن").tag(AppearanceMode.dark)
                    }
                }

                Section {
                    NavigationLink("إعدادات التنبيهات") { AlarmSettingsView() }
                    NavigationLink("التشغيل في الخلفية") {
                        SettingsRoute.backgroundRefresh.destination
                    }
                } header: {
                    Text("التنبيهات")
                } footer: {
                    Text("خلي التشغيل في الخلفية مفعل عشان توصلك التنبيهات والتطبيق مقفل.")
                }

                Section("التطبيق") {
                    row("الإصدار", AppVersionManager().version())
                    row("ينتهي في", MahaFormat.day(BuildDetails.default.calculateExpirationDate()))
                }
            }
            .navigationTitle("الإعدادات")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundColor(.secondary)
        }
    }
}

/// One-time settings for the Arabic, watch-only app. Everything else Maha has
/// set up, such as the connection and the alarms, stays as it is.
enum MahaSetup {
    private static let doneKey = "mahaSetupVersion"

    static func run() {
        guard UserDefaults.standard.integer(forKey: doneKey) < 1 else { return }
        // Meals since midnight need the insulin given before them.
        if Storage.shared.downloadDays.value < 2 {
            Storage.shared.downloadDays.value = 2
        }
        Storage.shared.appearanceMode.value = .system
        Storage.shared.remoteType.value = .none
        UserDefaults.standard.set(1, forKey: doneKey)
    }
}

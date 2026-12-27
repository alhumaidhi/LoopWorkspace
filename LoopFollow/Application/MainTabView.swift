// LoopFollow
// MainTabView.swift

import SwiftUI

struct MainTabView: View {
    @ObservedObject private var selectedTab = Observable.shared.selectedTabIndex
    @ObservedObject private var appearanceMode = Storage.shared.appearanceMode
    @ObservedObject private var activeBanner = Observable.shared.activeBanner

    @State private var showOnboarding = false

    init() {
        // Navigation and tab bars take their direction when they are created.
        UIView.appearance().semanticContentAttribute = .forceRightToLeft
    }

    var body: some View {
        // The banner sits in a VStack above the TabView (rather than a
        // .safeAreaInset) so the UIKit-hosted Home content is physically
        // pushed down too — safe-area changes don't propagate into
        // UIViewControllerRepresentable.
        VStack(spacing: 0) {
            if let message = activeBanner.value {
                AppBannerView(message: message)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            tabView
        }
        .animation(.easeInOut(duration: 0.25), value: activeBanner.value)
    }

    private var tabView: some View {
        TabView(selection: $selectedTab.value) {
            MahaHomeView()
                .tabItem { Label("الرئيسية", systemImage: "house") }
                .tag(0)
            AlarmsContainerView()
                .tabItem { Label("التنبيهات", systemImage: "alarm") }
                .tag(1)
            SnoozerView()
                .tabItem { Label("إسكات", systemImage: "bell.slash") }
                .tag(2)
            MahaSettingsView()
                .tabItem { Label("الإعدادات", systemImage: "gearshape") }
                .tag(3)
        }
        .environment(\.layoutDirection, .rightToLeft)
        .preferredColorScheme(appearanceMode.value.colorScheme)
        .onAppear {
            // Start the data pipeline as soon as the UI appears, independent of
            // tab layout. Without this, a user who moves Home into the Menu would
            // have no MainViewController — and therefore no data fetching, alarms,
            // or background audio — until they manually opened Home. Tying it to
            // onAppear (not app launch) keeps it off the BG-only refresh path.
            MahaSetup.run()
            MainViewController.bootstrap()
            SusuData.shared.start()

            // Show the first-run onboarding once for everyone. Returning users
            // get a prominent Skip on the welcome screen.
            if !Storage.shared.hasCompletedOnboarding.value {
                Observable.shared.isOnboardingActive.value = true
                showOnboarding = true
            } else {
                requestNotificationsIfAlarmsEnabled()
            }
        }
        .fullScreenCover(isPresented: $showOnboarding, onDismiss: {
            Observable.shared.isOnboardingActive.value = false

            // Covers both finishing and skipping onboarding — the notification
            // step lives inside the flow, so anyone who skips still needs it
            // handled here.
            requestNotificationsIfAlarmsEnabled()
        }) {
            OnboardingContainerView(onClose: { showOnboarding = false })
        }
    }

    /// Deferred-permission policy: only ask for notifications once there's an
    /// enabled alarm that needs them. Safe to call repeatedly — it's a no-op once
    /// the status is determined.
    private func requestNotificationsIfAlarmsEnabled() {
        if Storage.shared.alarms.value.contains(where: { $0.isEnabled }) {
            NotificationAuthorization.requestIfNeeded()
        }
    }
}

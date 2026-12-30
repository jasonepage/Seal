// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

//
//  SealApp.swift
//  Seal
//

import SwiftUI
import UserNotifications
import CloudKit

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Posted whenever a push arrives, HomeView listens and refreshes chats.
    static let messageArrived = Notification.Name("seal.messageArrived")

    /// A tap that belongs to the vault, kept until the vault is on screen,
    /// because the app opens on Swaps and may only just be starting.
    enum VaultStop { case home, weekly, keys }
    static var vaultStop: VaultStop?
    static let openVault = Notification.Name("seal.openVault")
    private static func goToVault(_ stop: VaultStop) {
        vaultStop = stop
        NotificationCenter.default.post(name: openVault, object: nil)
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        OwnerNotices.registerCategories()
        return true
    }

    // The completion handler form, not the async one: the async variant
    // carries the non-Sendable userInfo dictionary across an isolation
    // boundary and the compiler said so on every build. Nothing here reads
    // the payload; the push only wakes the phone (EstateDirectory).
    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        NotificationCenter.default.post(name: Self.messageArrived, object: nil)
        // The swap itself, now, so the widget has the name before the phone
        // is picked up. iOS allows about 30 seconds.
        let refresh = Task { await SwapStore.shared.refreshAll() }
        let limit = Task { try await Task.sleep(for: .seconds(20)); refresh.cancel() }
        Task { await refresh.value; limit.cancel(); completionHandler(.newData) }
    }

    /// A notification arriving while the app is open: refresh, and still
    /// show the banner. The only notifications Seal posts are the ones a
    /// person must not miss (CustodianNotices, OwnerNotices), so there is
    /// no case for hiding one because the app happens to be in front.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        NotificationCenter.default.post(name: Self.messageArrived, object: nil)
        return [.banner, .sound, .list]
    }

    /// A tap on a notification. A swap opens that swap, the weekly question
    /// opens the question, a key holder's new device opens Keys, and
    /// everything else lands on the vault, which says what is going on.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let identifier = response.notification.request.identifier
        if identifier.hasPrefix("seal.owner.weekly.") {
            Self.goToVault(.weekly)
        } else if identifier.hasPrefix("seal.owner.newdevice.") {
            Self.goToVault(.keys)
        } else if identifier.hasPrefix(OwnerNotices.checkInIdentifierPrefix) {
            // A check-in reminder, tapped or its "I'm still here" button.
            // Either way the app is now open, and opening it is the
            // check-in (OwnerNotices, CheckInIntent.swift). The flag is the
            // Siri one, so the home screen says "You are checked in." The
            // post runs a refresh in case the foreground one already ran.
            CheckInRequest.flag()
            NotificationCenter.default.post(name: Self.messageArrived, object: nil)
        } else if let sub = CKNotification(fromRemoteNotificationDictionary: response.notification.request.content.userInfo)?.subscriptionID,
                  sub.hasPrefix(SyncEngine.swapSubscription) {
            SwapStore.shared.wanted = String(sub.dropFirst(SyncEngine.swapSubscription.count))
        } else {
            Self.goToVault(.home)
        }
        completionHandler()
    }

    // APNs registration diagnostics, surfaced for triaging "push didn't work"
    // (HANDOFF). A failure here means CloudKit can't deliver via APNs at all.
    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        NSLog("Seal: APNs registered (%d-byte token)", deviceToken.count)
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NSLog("Seal: APNs registration FAILED: %@", error.localizedDescription)
    }
}

@main
struct SealApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    /// The one in-app purchase, alive for the whole app so the entitlement
    /// check happens once at launch and the transaction listener never
    /// goes away. Read with @Environment(SealPurchase.self).
    @State private var purchase = SealPurchase()
    /// For the app switcher cover (PrivacyShield.swift).
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // FR-22: must run before ContentView creates the stores.
        DemoFixtures.prepare()
        // Swaps need no account, and a push can start the app with no screen.
        SwapStore.shared.load(identity: nil)
        // DEBUG only: the in-target test suites (Seal/SelfTest). Asserts on
        // any failure so a broken crypto or state machine change cannot be
        // missed by a developer running the app.
        SelfTest.runAtLaunchIfDebug()
        // Covers the app switcher's snapshot (PrivacyShield.swift).
        PrivacyShield.shared.install()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(purchase)
                .task {
                    purchase.startListening()
                    await purchase.refresh()
                }
        }
        .onChange(of: scenePhase) { _, phase in
            PrivacyShield.shared.update(for: phase)
            // Back from the App Store after redeeming a code, or from
            // Settings after a restore elsewhere: ask Apple again.
            if phase == .active { Task { await purchase.refresh() } }
        }
    }
}

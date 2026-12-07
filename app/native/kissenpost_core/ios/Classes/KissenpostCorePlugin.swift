import Flutter
import LocalAuthentication
import Security
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// Speicherort und Schlüsselbund für Kissenpost.
///
/// Der Schlüssel für den verschlüsselten App-Speicher liegt im iOS-Schlüsselbund, nur auf diesem
/// Gerät (kein iCloud-Schlüsselbund, nicht in Backups) und erst nach dem ersten Entsperren lesbar.
public class KissenpostCorePlugin: NSObject, FlutterPlugin, UIDocumentPickerDelegate {
    private static let service = "de.kissenpost.core"
    private static let account = "storage-key-v1"

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "kissenpost/platform", binaryMessenger: registrar.messenger())
        let instance = KissenpostCorePlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
        // Für das Push-Token von Apple (didRegisterForRemoteNotifications)
        registrar.addApplicationDelegate(instance)
    }

    /// Wartet auf das Token von Apple
    private var pendingPush: FlutterResult?

    /// Wartet auf die Auswahl im Dateidialog
    private var pendingFile: FlutterResult?
    private var pendingIsSave = false
    private var exportURL: URL?

    private func topController() -> UIViewController? {
        var top = (UIApplication.shared.windows.first(where: { $0.isKeyWindow }) ?? UIApplication.shared.windows.first)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    private func saveFile(name: String, data: Data, result: @escaping FlutterResult) {
        guard pendingFile == nil, let top = topController() else {
            result(false)
            return
        }
        // Der Dialog braucht eine Datei. Sie ist schon verschlüsselt und wird danach gelöscht.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = dir.appendingPathComponent(name)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            result(false)
            return
        }
        let picker: UIDocumentPickerViewController
        if #available(iOS 14.0, *) {
            picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        } else {
            picker = UIDocumentPickerViewController(url: url, in: .exportToService)
        }
        picker.delegate = self
        pendingFile = result
        pendingIsSave = true
        exportURL = dir
        top.present(picker, animated: true)
    }

    private func pickFile(result: @escaping FlutterResult) {
        guard pendingFile == nil, let top = topController() else {
            result(nil)
            return
        }
        let picker: UIDocumentPickerViewController
        if #available(iOS 14.0, *) {
            picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
        } else {
            picker = UIDocumentPickerViewController(documentTypes: ["public.data"], in: .import)
        }
        picker.delegate = self
        pendingFile = result
        pendingIsSave = false
        top.present(picker, animated: true)
    }

    private func finishFile(_ urls: [URL]?) {
        let result = pendingFile
        pendingFile = nil
        if let dir = exportURL {
            try? FileManager.default.removeItem(at: dir)
            exportURL = nil
        }
        if pendingIsSave {
            result?(urls != nil)
            return
        }
        guard let url = urls?.first else {
            result?(nil)
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 64 * 1024 * 1024 {
            result?(nil)
            return
        }
        if let data = try? Data(contentsOf: url) {
            result?(FlutterStandardTypedData(bytes: data))
        } else {
            result?(nil)
        }
    }

    public func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finishFile(urls)
    }

    public func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finishFile(nil)
    }

    /// Verdeckt den Inhalt, solange die App nicht im Vordergrund ist (Übersicht der offenen Apps).
    private var cover: UIView?

    public func applicationWillResignActive(_ application: UIApplication) {
        guard cover == nil, let window = application.windows.first(where: { $0.isKeyWindow }) ?? application.windows.first else { return }
        let view = UIView(frame: window.bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.backgroundColor = UIColor(red: 0.07, green: 0.08, blue: 0.11, alpha: 1)
        view.isAccessibilityElement = false
        window.addSubview(view)
        cover = view
    }

    public func applicationDidBecomeActive(_ application: UIApplication) {
        cover?.removeFromSuperview()
        cover = nil
    }

    public func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        pendingPush?(hex)
        pendingPush = nil
    }

    public func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        pendingPush?(nil)
        pendingPush = nil
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "dataDir":
            do {
                result(try Self.dataDir())
            } catch {
                result(FlutterError(code: "storage", message: nil, details: nil))
            }
        case "loadKey":
            var item: CFTypeRef?
            var query = Self.baseQuery()
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecItemNotFound {
                result(nil)
            } else if status == errSecSuccess, let data = item as? Data, let key = String(data: data, encoding: .utf8) {
                result(key)
            } else {
                result(FlutterError(code: "keychain", message: "\(status)", details: nil))
            }
        case "saveKey":
            guard let args = call.arguments as? [String: Any], let key = args["key"] as? String, let data = key.data(using: .utf8) else {
                result(FlutterError(code: "invalid", message: nil, details: nil))
                return
            }
            SecItemDelete(Self.baseQuery() as CFDictionary)
            var query = Self.baseQuery()
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let status = SecItemAdd(query as CFDictionary, nil)
            if status == errSecSuccess {
                result(nil)
            } else {
                result(FlutterError(code: "keychain", message: "\(status)", details: nil))
            }
        case "deleteKey":
            SecItemDelete(Self.baseQuery() as CFDictionary)
            result(nil)
        case "pushRegister":
            // Fragt nach der Erlaubnis für Mitteilungen und holt das Push-Token von Apple.
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                DispatchQueue.main.async {
                    if !granted {
                        result(nil)
                        return
                    }
                    self.pendingPush?(nil)
                    self.pendingPush = result
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
        case "saveFile":
            let args = call.arguments as? [String: Any]
            guard let name = args?["name"] as? String, let data = args?["data"] as? FlutterStandardTypedData else {
                result(false)
                return
            }
            saveFile(name: name, data: data.data, result: result)
        case "pickFile":
            pickFile(result: result)
        case "biometricAvailable":
            result(LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil))
        case "authenticate":
            let context = LAContext()
            context.localizedFallbackTitle = ""
            guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
                result(false)
                return
            }
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Kissenpost entsperren") { ok, _ in
                DispatchQueue.main.async { result(ok) }
            }
        case "clearNotifications":
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private static func baseQuery() -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }

    private static func dataDir() throws -> String {
        let fm = FileManager.default
        var dir = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("kissenpost", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication,
        ])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try dir.setResourceValues(values)
        return dir.path
    }
}

import ServiceManagement

/// Starting with the Mac. It shows in System Settings, General, Login Items, and can be turned off there too.
@MainActor enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func turnOn(asked: Bool = true) {
        try? SMAppService.mainApp.register()
        // Turned off in System Settings before: only the owner can turn it on again, and only there.
        if asked, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
    static func turnOff() { try? SMAppService.mainApp.unregister() }
}

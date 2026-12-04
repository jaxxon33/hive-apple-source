import Foundation

enum AppIdentity {
    #if HIVE2
    static let name = "Hive 2"
    static let tokenService = HiveCredentialScope.service("au.net.x.hive2.device")
    static let showsTelemetry = true
    #else
    static let name = "Hive"
    static let tokenService = "au.net.x.hivetv"
    static let showsTelemetry = false
    #endif
}

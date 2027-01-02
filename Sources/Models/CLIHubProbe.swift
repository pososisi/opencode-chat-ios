import Foundation

struct CLIHubProbe {
    let os: String
    let arch: String
    let cores: String
    let nativeHint: String?
    let distro: String?
    let ramKiB: Int64?
    let python: Bool
    let git: Bool
    let apt: Bool
    let missing: [String]
    let state: ManagedCLIHubInventory.State?
    var installed: Bool { state?.verifiedInstalled == true }
    let browserFound: Bool?
    let raeNodeReady: Bool?

    init?(_ output: String, expectsManagedStatus: Bool) {
        let lines = output.components(separatedBy: .newlines)
        func value(_ key: String) -> String? {
            lines.first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) }
        }
        guard lines.filter({ $0 == "OPENED_CLI_CHECK_OK" }).count == 1,
              let os = value("OPENED_CLI_OS"), let arch = value("OPENED_CLI_ARCH") else { return nil }
        if expectsManagedStatus {
            // An absent, malformed or duplicate status marker is not proof that the
            // package is absent. Fail closed instead of offering a second install.
            guard let actual = ManagedIntegrationActivation.parse(output) else { return nil }
            if !actual.installed { state = .notInstalled }
            else if actual.enabled == false { state = .disabled }
            else if actual.isolation == "ready" { state = .installed }
            else if actual.isolation == "network-shared" { state = .networkShared }
            else { state = .unavailable }
        } else {
            state = nil
        }
        self.os = os; self.arch = arch
        cores = value("OPENED_CLI_CORES") ?? "—"
        nativeHint = value("OPENED_CLI_NATIVE_HINT")
        distro = value("OPENED_CLI_DISTRO")
        ramKiB = value("OPENED_CLI_RAM").flatMap { Int64($0) }
        python = value("OPENED_CLI_PYTHON") == "1"
        git = value("OPENED_CLI_GIT") == "1"
        apt = value("OPENED_CLI_APT") == "1"
        browserFound = value("OPENED_CLI_BROWSER").map { $0 == "1" }
        raeNodeReady = value("OPENED_CLI_RAE_NODE").map { $0 == "1" }
        missing = lines.filter { $0.hasPrefix("OPENED_CLI_MISSING=") }.map { String($0.dropFirst("OPENED_CLI_MISSING=".count)) }
    }
}

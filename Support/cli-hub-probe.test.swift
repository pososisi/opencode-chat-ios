import Foundation

@main struct CLIHubProbeTests {
    static func main() {
        let host = "OPENED_CLI_OS=Linux\nOPENED_CLI_ARCH=x86_64\nOPENED_CLI_CORES=8\n"
        let done = "OPENED_CLI_CHECK_OK\n"
        func observation(_ status: String) -> CLIHubProbe? {
            CLIHubProbe(host + status + done, expectsManagedStatus: true)
        }
        func installed(_ enabled: Int, _ isolation: String) -> String {
            "OPENED_INTEGRATION_INSTALLED=1\nOPENED_INTEGRATION_ENABLED=\(enabled)\nOPENED_ISOLATION=\(isolation)\nOPENED_CLI_INSTALLED=1\n"
        }
        for (enabled, isolation, state) in [(1, "ready", ManagedCLIHubInventory.State.installed),
                                             (1, "network-shared", .networkShared),
                                             (0, "ready", .disabled),
                                             (1, "unavailable", .unavailable)] {
            let first = observation(installed(enabled, isolation))
            let reopened = observation(installed(enabled, isolation))
            precondition(first?.installed == true && reopened?.state == state && reopened?.installed == true)
        }
        let absent = observation("OPENED_INTEGRATION_INSTALLED=0\nOPENED_ISOLATION=ready\n")
        precondition(absent?.state == .notInstalled && absent?.installed == false)
        precondition(observation("") == nil)
        precondition(observation("OPENED_CLI_INSTALLED=1\n") == nil)
        precondition(observation("OPENED_INTEGRATION_INSTALLED=1\nOPENED_ISOLATION=ready\n") == nil)
        precondition(observation(installed(1, "ready") + "OPENED_INTEGRATION_INSTALLED=0\n") == nil)
        precondition(observation(installed(1, "ready") + done) == nil)
        precondition(CLIHubProbe(host + installed(1, "ready"), expectsManagedStatus: true) == nil)
        precondition(CLIHubProbe(host + done, expectsManagedStatus: false)?.installed == false)
        print("CLIHub status parser: installed/disabled/unavailable/reopened, absent and malformed observations passed")
    }
}

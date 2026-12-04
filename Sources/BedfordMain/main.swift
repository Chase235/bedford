import BedfordApp
import Foundation

MainActor.assumeIsolated {
    BedfordLauncher.run(arguments: CommandLine.arguments)
}

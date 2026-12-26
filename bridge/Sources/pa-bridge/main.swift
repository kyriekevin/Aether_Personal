import Foundation
import PersonalSpacesBridge

let exitCode = BridgeCLI.run(arguments: Array(CommandLine.arguments.dropFirst()))
exit(exitCode)

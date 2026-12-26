// Quits the running copies of Nab that were built with the named
// configurations, or every copy when none is named.

import ScriptSupport

do {
    let named = try CommandLine.arguments.dropFirst().map(BuildConfiguration.init(argument:))
    for configuration in named.isEmpty ? BuildConfiguration.allCases : named {
        try quitNab(configuration)
    }
} catch {
    fail(error)
}

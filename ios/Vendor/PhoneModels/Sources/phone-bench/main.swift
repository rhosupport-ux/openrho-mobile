import PhoneModelsBench

// phone-bench small|big asks|speed|search : on a Mac, on its processor (a rented Mac's graphics chip is shared and proves nothing).
let model: BenchModel = CommandLine.arguments.contains("big") ? .big : .small
if CommandLine.arguments.contains("asks") { try await twentyAsks(model, .processor) }
if CommandLine.arguments.contains("speed") { try await speed(model, .processor) }
if CommandLine.arguments.contains("search") { try await oneSearch(model, .processor) }

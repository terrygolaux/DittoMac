import Foundation

// A closed pipe (`dittomac list | head`) ends the process quietly, as with other tools.
signal(SIGPIPE, SIG_DFL)

let directory = URL.applicationSupportDirectory.appending(path: "DittoMac", directoryHint: .isDirectory)

func history() throws -> [ClipItem] {
    let database = directory.appending(path: "history.sqlite")
    guard FileManager.default.fileExists(atPath: database.path) else {
        throw CLI.Failure(description: "no history yet at \(database.path)")
    }
    return CLI.ordered(try HistoryDatabase.readItems(at: database))
}

func write(_ text: String, to handle: FileHandle = .standardOutput) {
    handle.write(Data(text.utf8))
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    switch arguments.first {
    case "list" where arguments.count == 1:
        write(CLI.list(try history()))
    case "get" where arguments.count == 2:
        write(try CLI.content(number: arguments[1], in: history(), directory: directory))
    default:
        write(CLI.usage, to: .standardError)
        exit(64)
    }
} catch {
    write("dittomac: \(error)\n", to: .standardError)
    exit(1)
}

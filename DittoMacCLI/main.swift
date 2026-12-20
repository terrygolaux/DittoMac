import Foundation

// A closed pipe (`dittomac list | head`) ends the process quietly, as with other tools.
signal(SIGPIPE, SIG_DFL)

let directory = URL.applicationSupportDirectory.appending(path: "DittoMac", directoryHint: .isDirectory)

/// Never creates the key: that is the app's job.
func cipher() throws -> HistoryCipher {
    guard let key = try HistoryKeySource.keychain.read() else {
        throw CLI.Failure(description: "no key in the keychain: open Ditto Mac once")
    }
    return HistoryCipher(key: key)
}

func history(_ cipher: HistoryCipher) throws -> [ClipItem] {
    let database = directory.appending(path: "history.sqlite")
    guard FileManager.default.fileExists(atPath: database.path) else {
        throw CLI.Failure(description: "no history yet at \(database.path)")
    }
    return CLI.ordered(try HistoryDatabase.readItems(at: database, cipher: cipher))
}

func write(_ text: String, to handle: FileHandle = .standardOutput) {
    handle.write(Data(text.utf8))
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    switch arguments.first {
    case "list" where arguments.count == 1:
        write(CLI.list(try history(cipher())))
    case "get" where arguments.count == 2:
        let cipher = try cipher()
        let items = try history(cipher)
        let content = try CLI.content(number: arguments[1], in: items, directory: directory, cipher: cipher)
        if content.starts(with: [0x89, 0x50, 0x4E, 0x47]), isatty(STDOUT_FILENO) != 0 {
            throw CLI.Failure(description: "entry \(arguments[1]) is an image: redirect it, as in `> image.png`")
        }
        FileHandle.standardOutput.write(content)
    default:
        write(CLI.usage, to: .standardError)
        exit(64)
    }
} catch {
    write("dittomac: \(error)\n", to: .standardError)
    exit(1)
}

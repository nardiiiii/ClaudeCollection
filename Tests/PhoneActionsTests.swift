import Foundation
import Testing
@testable import ClaudeCollection

@MainActor
@Suite struct PhoneActionsTests {
    private final class Permission { var canWrite = true }
    private let world = FakeWorld()
    private let defaults = temporaryDefaults()
    private let permission = Permission()
    private let folder = URL(fileURLWithPath: realPath(temporaryFolder().path))
    private let trash = temporaryFolder()
    private let manager: ChatManager
    private let content: PhoneContent
    private let actions: PhoneActions

    init() {
        let world = world, project = Project(name: "Prova", path: folder.path, root: "/", location: "", isContainer: false, chats: []), trash = trash
        manager = ChatManager(defaults: defaults, locate: { ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358") },
                              makeBackend: { _, _, _, extra in world.extra = extra; return world.backend })
        FolderTrust.trust(folder.path, defaults: defaults)
        var source = PhoneSource(projects: { [project] }, manager: manager, listChats: { _ in [ChatFile(url: URL(fileURLWithPath: "/c/salvata.jsonl"), modified: .now, sizeBytes: 1)] })
        source.trash = { try FileManager.default.moveItem(at: $0, to: trash.appendingPathComponent($0.lastPathComponent)) }
        content = PhoneContent(source: source)
        actions = PhoneActions(content: content, defaults: defaults)
    }

    private func id(_ n: Int) -> String { String(format: "%032x", n) }

    @discardableResult
    private func act(_ name: String, _ params: JSONObject = [:], id: String? = nil, device: String = "d1", with other: PhoneActions? = nil) async throws -> JSONObject {
        let body: JSONObject = ["id": id ?? self.id(.random(in: 1000..<1_000_000_000)), "name": name, "params": params.merging(["project": PhoneContent.id(folder.path)]) { a, _ in a }]
        let answer = await (other ?? actions).perform(try JSONSerialization.data(withJSONObject: body), device: device) { [permission] in permission.canWrite }
        return (try? JSONSerialization.jsonObject(with: answer.body)) as? JSONObject ?? ["state": answer.status]
    }
    private func outcome(_ id: String, device: String = "d1") throws -> String {
        let answer = actions.outcome(id, device: device)
        return ((try? JSONSerialization.jsonObject(with: answer.body)) as? JSONObject)?["state"] as? String ?? answer.status
    }
    private func write(_ name: String, _ text: String = "x") throws {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    private func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) }
    private func version(_ name: String) -> String { PhoneText.version(of: folder.appendingPathComponent(name)) ?? "" }

    // MARK: At most once

    @Test func theSameActionTwiceHappensOnce() async throws {
        let first = try await act("file.create", ["folder": "", "name": "a.txt"], id: id(1)), second = try await act("file.create", ["folder": "", "name": "a.txt"], id: id(1))
        #expect(first["state"] as? String == "done" && second["state"] as? String == "done")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["a.txt"])
        let later = PhoneActions(content: content, defaults: defaults) // the app opened again
        try await act("file.create", ["folder": "", "name": "a.txt"], id: id(1), with: later)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["a.txt"])
        #expect(try outcome(id(1), device: "d2").hasPrefix("404"))
    }

    /// The phone was told that it had not arrived, and the user may have done something else since.
    @Test func aLateCopyDoesNothing() async throws {
        #expect(try outcome(id(2)) == "unknown")
        #expect(try await act("file.create", ["folder": "", "name": "a.txt"], id: id(2))["state"] as? String == "unknown")
        #expect(!exists("a.txt"))
    }

    @Test func nothingOfWhatWasAskedIsSaved() async throws {
        try await act("file.create", ["folder": "", "name": "segreto.txt"])
        let saved = try #require(defaults.data(forKey: "phoneActions"))
        #expect(!String(decoding: saved, as: UTF8.self).contains("segreto"))
    }

    @Test func thePermissionIsAskedAgainRightBeforeActing() async throws {
        let answers = [true, false]
        var asked = 0
        let body = try JSONSerialization.data(withJSONObject: ["id": id(3), "name": "chat.open", "params": ["project": PhoneContent.id(folder.path)]] as JSONObject)
        let answer = await actions.perform(body, device: "d1") { defer { asked += 1 }; return answers[min(asked, 1)] }
        #expect(String(decoding: answer.body, as: UTF8.self).contains("readOnly"))
        #expect(manager.chats.isEmpty)
    }

    // MARK: Chats

    @Test func fullAccessNeverStartsFromAPhone() async throws {
        defaults.set("--dangerously-skip-permissions --permission-mode bypassPermissions --verbose", forKey: "extraFlags")
        let answer = try await act("chat.open")
        let chat = try #require((answer["result"] as? JSONObject)?["chat"] as? String)
        #expect(world.extra == ["--verbose"])
        #expect(world.starts.last?.mode == .auto)
        world.transports[0].becomeReady(mode: "auto")
        #expect(try await act("chat.setMode", ["chat": chat, "mode": "bypassPermissions"])["code"] as? String == "modeNotAllowed")
        #expect(manager.chat(id: chat)?.shownMode == .auto)
        #expect(try await act("chat.setMode", ["chat": chat, "mode": "plan"])["state"] as? String == "done")
    }

    @Test func aChatOpenedFromAPhoneLeavesTheScreenOfTheMacAsItIs() async throws {
        let shown = manager.open(path: folder.path, session: nil, installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        try await act("chat.open")
        #expect(manager.chats.count == 2 && manager.visible[folder.path] == shown.id)
    }

    /// Two programs on the same conversation would each ignore what the other writes.
    @Test func aChatInUseElsewhereAsksFirst() async throws {
        #expect(try await act("chat.send", ["chat": "salvata", "text": "ciao"])["code"] as? String == "inUse")
        #expect(manager.chats.isEmpty)
        #expect(try await act("chat.send", ["chat": "salvata", "text": "ciao", "confirmed": true])["state"] as? String == "done")
        #expect(manager.chat(id: "salvata") != nil)
    }

    @Test func aFolderNotTrustedIsRefused() async throws {
        defaults.removeObject(forKey: "trustedFolders")
        for key in defaults.dictionaryRepresentation().keys where key.lowercased().contains("trust") { defaults.removeObject(forKey: key) }
        #expect(try await act("chat.open")["code"] as? String == "untrusted")
        #expect(manager.chats.isEmpty)
    }

    @Test func anExpiredConsentApprovesNothingElse() async throws {
        let chat = manager.open(path: folder.path, session: nil, installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        world.transports[0].becomeReady()
        chat.send("vai")
        for event in try fixture("comando-con-consenso") where chat.pending.isEmpty { world.transports[0].onEvents([event]) }
        #expect(chat.pending.count == 1)
        #expect(try await act("chat.answer", ["chat": chat.id, "request": "vecchia", "decision": "allow"])["code"] as? String == "staleRequest")
        #expect(chat.pending.count == 1)
    }

    /// Whatever files a phone names, they would be read by Claude.
    @Test func aPhoneAttachesOnlyWhatItSentOrSeesInTheProject() async throws {
        let chat = manager.open(path: folder.path, session: nil, installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        world.transports[0].becomeReady()
        try write(".env")
        for files in [["/etc/passwd"], ["../fuori.txt"], [".env"], [""]] {
            #expect(try await act("chat.send", ["chat": chat.id, "text": "ciao", "files": files])["code"] as? String == "notAllowed")
        }
        #expect(try await act("chat.send", ["chat": chat.id, "text": "ciao", "attachments": [id(7)]])["code"] as? String == "attachmentMissing")
        #expect(world.transports[0].messages.isEmpty)
    }

    @Test func aChatAtWorkClosesOnlyAfterAConfirmation() async throws {
        let chat = manager.open(path: folder.path, session: nil, installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        world.transports[0].becomeReady()
        chat.send("lavora")
        #expect(try await act("chat.close", ["chat": chat.id])["code"] as? String == "needsConfirmation")
        #expect(manager.chats.count == 1)
        #expect(try await act("chat.close", ["chat": chat.id, "confirmed": true])["state"] as? String == "done")
        #expect(manager.chats.isEmpty)
    }

    /// Two phones, or a notice already over: the last message must not leave again by itself.
    @Test func aMessageIsSentAgainOnlyWhileTheChatOffersIt() async throws {
        let chat = manager.open(path: folder.path, session: nil, installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        let t = world.transports[0]
        t.becomeReady()
        chat.send("ciao")
        #expect(try await act("chat.perform", ["chat": chat.id, "action": "retry"])["code"] as? String == "changed")
        t.onEvents([.turnEnded(isError: true, message: "Errore del servizio")])
        #expect(try await act("chat.perform", ["chat": chat.id, "action": "login"])["code"] as? String == "notAllowed")
        #expect(try await act("chat.perform", ["chat": chat.id, "action": "retry"])["state"] as? String == "done")
        #expect(try await act("chat.perform", ["chat": chat.id, "action": "retry"])["code"] as? String == "changed")
        #expect(t.messages == ["ciao", "ciao"])
    }

    // MARK: Files

    @Test func onlyVisibleElementsInsideTheProjectChange() async throws {
        try write("a.txt")
        try write(".env")
        try write("../fuori-\(folder.lastPathComponent).txt")
        let outside = "../fuori-\(folder.lastPathComponent).txt"
        for path in ["", "/", ".env", outside, "./"] {
            for (name, more) in [("file.trash", ["confirmed": true] as JSONObject), ("file.rename", ["name": "b.txt"]), ("file.move", ["folder": ""]), ("file.duplicate", [:])] {
                let answer = try await act(name, more.merging(["path": path, "version": version(path)]) { $1 })
                #expect(answer["state"] as? String == "refused", "\(name) \(path)")
            }
        }
        for (key, value) in [("name", ".nascosto"), ("name", "../b.txt"), ("name", "c/b.txt"), ("folder", ".."), ("folder", "/tmp")] {
            #expect(try await act("file.create", (["folder": "", "name": "b.txt"] as JSONObject).merging([key: value]) { $1 })["state"] as? String == "refused", "\(value)")
        }
        #expect(try await act("file.rename", ["path": "a.txt", "name": ".b", "version": version("a.txt")])["code"] as? String == "notAllowed")
        #expect(exists("a.txt") && exists(".env") && exists(outside))
    }

    @Test func aFileThatChangedIsLeftAlone() async throws {
        try write("a.txt", "prima")
        let seen = version("a.txt")
        try write("a.txt", "dopo, più lungo")
        for (name, more) in [("file.trash", ["confirmed": true] as JSONObject), ("file.rename", ["name": "b.txt"])] {
            #expect(try await act(name, more.merging(["path": "a.txt", "version": seen]) { $1 })["code"] as? String == "changed")
        }
        #expect(exists("a.txt"))
    }

    @Test func nothingIsOverwritten() async throws {
        try write("a.txt", "a")
        try write("b.txt", "b")
        try write("c/a.txt", "c")
        #expect(try await act("file.rename", ["path": "a.txt", "name": "b.txt", "version": version("a.txt")])["code"] as? String == "nameTaken")
        #expect((try await act("file.move", ["path": "a.txt", "folder": "c", "version": version("a.txt")])["result"] as? JSONObject)?["path"] as? String == "c/a 2.txt")
        #expect((try await act("file.create", ["folder": "", "name": "b.txt"])["result"] as? JSONObject)?["path"] as? String == "b 2.txt")
        #expect(try String(contentsOf: folder.appendingPathComponent("b.txt"), encoding: .utf8) == "b")
        #expect(try String(contentsOf: folder.appendingPathComponent("c/a.txt"), encoding: .utf8) == "c")
        #expect(try await act("file.rename", ["path": "b.txt", "name": "B.txt", "version": version("b.txt")])["state"] as? String == "done")
    }

    @Test func aFolderWhereClaudeWorksStays() async throws {
        try write("c/a.txt")
        manager.open(path: folder.appendingPathComponent("c").path, session: nil, installation: ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358"))
        #expect(try await act("file.trash", ["path": "c", "version": version("c"), "confirmed": true])["code"] as? String == "busy")
        #expect(exists("c/a.txt"))
    }

    @Test func deletingAsksAndGoesToTheTrash() async throws {
        try write("a.txt")
        #expect(try await act("file.trash", ["path": "a.txt", "version": version("a.txt")])["code"] as? String == "needsConfirmation")
        #expect(exists("a.txt"))
        #expect(try await act("file.trash", ["path": "a.txt", "version": version("a.txt"), "confirmed": true])["state"] as? String == "done")
        #expect(FileManager.default.fileExists(atPath: trash.appendingPathComponent("a.txt").path))
    }

    // MARK: Git

    // MARK: Projects

    private final class Seen { var trusted: [String] = [], moved: [[String]] = [], rescans = 0 }

    /// A base folder with a project in it, that the phone may act on.
    private func base() throws -> (actions: PhoneActions, root: URL, project: URL, seen: Seen) {
        let root = folder.appendingPathComponent("base"), project = root.appendingPathComponent("uno"), seen = Seen(), trash = trash
        try write("base/uno/CLAUDE.md")
        let list = [Project(name: "base", path: root.path, root: root.path, location: "", isContainer: true, chats: []),
                    Project(name: "uno", path: project.path, root: root.path, location: "", isContainer: false, chats: [])]
        var source = PhoneSource(projects: { list }, manager: manager, listChats: { _ in [] })
        source.trash = { try FileManager.default.moveItem(at: $0, to: trash.appendingPathComponent($0.lastPathComponent)) }
        source.trust = { seen.trusted.append($0) }
        source.folderMoved = { seen.moved.append([$0, $1]) }
        source.projectsChanged = { seen.rescans += 1 }
        return (PhoneActions(content: PhoneContent(source: source), defaults: defaults), root, project, seen)
    }

    /// Trust lets Claude work without the question of Claude Code: a phone must not give it to a folder that was already there.
    @Test func onlyAFolderJustCreatedIsTrusted() async throws {
        let (actions, root, project, seen) = try base(), id = PhoneContent.id(root.path)
        #expect(try await act("project.create", ["project": id, "name": "uno"], with: actions)["code"] as? String == "nameTaken")
        #expect(try await act("project.create", ["project": id, "name": "../fuori"], with: actions)["code"] as? String == "invalidName")
        #expect(try await act("project.create", ["project": PhoneContent.id(project.path), "name": "dentro"], with: actions)["code"] as? String == "notAllowed")
        #expect(seen.trusted.isEmpty)
        let new = root.appendingPathComponent("due"), answer = try await act("project.create", ["project": id, "name": " due "], with: actions)
        #expect((answer["result"] as? JSONObject)?["project"] as? String == PhoneContent.id(new.path))
        #expect(seen.trusted == [new.path] && seen.rescans == 1)
        #expect(try String(contentsOf: new.appendingPathComponent("CLAUDE.md"), encoding: .utf8) == "# due\n")
    }

    @Test func aProjectMovesOnlyAfterTheQuestionAndWithoutOpenChats() async throws {
        let (actions, root, project, seen) = try base(), id = PhoneContent.id(project.path)
        let installation = ClaudeInstallation(binary: existingProgram, environment: [:], version: "2.1.358")
        let chat = manager.open(path: project.path, session: nil, title: nil, installation: installation)
        for name in ["project.rename", "project.trash"] {
            #expect(try await act(name, ["project": id, "name": "due", "confirmed": true], with: actions)["code"] as? String == "busy")
        }
        manager.close(chat)
        for name in ["project.rename", "project.trash"] {
            #expect(try await act(name, ["project": id, "name": "due"], with: actions)["code"] as? String == "needsConfirmation")
            #expect(try await act(name, ["project": PhoneContent.id(root.path), "name": "due", "confirmed": true], with: actions)["code"] as? String == "notAllowed")
        }
        #expect(exists("base/uno/CLAUDE.md") && seen.moved.isEmpty)
        #expect(try await act("project.rename", ["project": id, "name": "due", "confirmed": true], with: actions)["state"] as? String == "done")
        #expect(exists("base/due/CLAUDE.md") && !exists("base/uno"))
        #expect(seen.moved == [[project.path, root.appendingPathComponent("due").path]])
    }

    @Test func onlyTheConfirmedBranchIsPushed() async throws {
        let repo = try TemporaryRepository(), other = try TemporaryRepository()
        try other.git("config", "receive.denyCurrentBranch", "ignore")
        try repo.commit("uno")
        try repo.git("remote", "add", "origin", other.path)
        try repo.git("push", "-q", "-u", "origin", "main")
        try repo.commit("due")
        let project = Project(name: "R", path: repo.path, root: "/", location: "", isContainer: false, chats: [])
        let content = PhoneContent(source: PhoneSource(projects: { [project] })), actions = PhoneActions(content: content, defaults: defaults)
        func push(_ branch: String) async throws -> JSONObject { try await act("git.push", ["project": PhoneContent.id(repo.path), "branch": branch, "confirmed": true], with: actions) }
        #expect(try await push("altro")["code"] as? String == "changed")
        #expect(try await push("main")["state"] as? String == "done")
        for _ in 0..<500 where !content.transfers.all.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(try other.git("log", "--format=%s", "main") == "due\nuno")
    }

    private func repository() throws -> (TemporaryRepository, PhoneContent, String) {
        let repo = try TemporaryRepository()
        try repo.git("config", "user.name", "T")
        try repo.git("config", "user.email", "t@example.com")
        try repo.git("config", "commit.gpgsign", "false")
        let project = Project(name: "R", path: repo.path, root: "/", location: "", isContainer: false, chats: [])
        var source = PhoneSource(projects: { [project] })
        source.gitRecords = defaults
        return (repo, PhoneContent(source: source), PhoneContent.id(repo.path))
    }

    /// The phone shows the question, but it is the Mac that must not act without an answer, nor from another place.
    @Test func aGitActionNeedsItsQuestionAndStartsFromWhereItWasAsked() async throws {
        let (repo, content, project) = try repository()
        try repo.commit("uno")
        try repo.commit("due")
        let actions = PhoneActions(content: content, defaults: defaults), latest = try repo.git("rev-parse", "HEAD")
        let action = GitAction(kind: .reset, commit: try repo.git("rev-parse", "HEAD~1")).json
        func run(_ name: String, _ more: JSONObject = [:]) async throws -> JSONObject { try await act(name, ["project": project, "action": action].merging(more) { $1 }, with: actions) }
        let answer = try await run("git.begin"), form = GitForm(try #require((answer["result"] as? JSONObject)?["form"] as? JSONObject)), head = try #require(form.head)
        #expect(try repo.git("rev-parse", "HEAD") == latest)
        #expect(try await run("git.perform", ["values": ["mode": "hard"], "head": head])["code"] as? String == "needsConfirmation")
        #expect(try await run("git.perform", ["values": ["mode": "hard"], "confirmed": true])["code"] as? String == "needsConfirmation")
        #expect(try repo.git("rev-parse", "HEAD") == latest)
        #expect(try await run("git.perform", ["values": ["mode": "hard"], "head": head, "confirmed": true])["state"] as? String == "done")
        #expect(try repo.git("log", "--format=%s") == "uno")
    }

    /// From a phone files only go to the Trash, and the configuration of the Mac is not its business.
    @Test func whatIsOnlyForTheMacIsNeitherOfferedNorDone() async throws {
        let (repo, content, project) = try repository()
        try repo.commit("uno")
        try repo.write("a", to: "nuovo.txt")
        let actions = PhoneActions(content: content, defaults: defaults)
        #expect(try await act("git.perform", ["project": project, "action": GitAction(kind: .cleanFiles).json, "values": [:] as JSONObject, "confirmed": true], with: actions)["code"] as? String == "notAllowed")
        #expect(FileManager.default.fileExists(atPath: repo.path + "/nuovo.txt"))
        for values in [["step": "uncommitted"], [:], ["file": "unstaged\0nuovo.txt"]] {
            let answer = await content.answer("/api/git/menu", values.merging(["project": project]) { $1 })
            let text = String(decoding: answer.body, as: UTF8.self)
            #expect(text.contains("\"action\""))
            #expect(!text.contains("cleanFiles") && !text.contains("globalUser") && !text.contains(repo.path) && !text.contains(repo.path.replacingOccurrences(of: "/", with: "\\/")))
        }
    }

    /// The names of the steps become arguments of Git.
    @Test func aStepThatIsNotInTheGraphIsRefused() async throws {
        let (repo, content, project) = try repository()
        try repo.commit("uno")
        let actions = PhoneActions(content: content, defaults: defaults)
        #expect(try await act("git.begin", ["project": project, "action": GitAction(kind: .compareFiles, commit: "--output=x").json], with: actions)["code"] as? String == "changed")
        for values in [["commit": "--output=x"], ["commit": try repo.git("rev-parse", "HEAD"), "with": "--output=x"]] {
            #expect(await content.answer("/api/git", values.merging(["project": project]) { $1 }).status.hasPrefix("404"))
        }
    }
}

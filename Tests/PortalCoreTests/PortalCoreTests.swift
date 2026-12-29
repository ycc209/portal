import Foundation
import Testing
@testable import PortalCore

private let home = "/Users/me"
private func address(_ port: Int, to backend: Int?, isPublic: Bool = false) -> TailAddress {
    TailAddress(url: "https://mac.tail1.ts.net:\(port)/", port: port, isPublic: isPublic, backendPort: backend)
}
private func listener(_ port: Int, _ project: String? = nil, app: String? = nil) -> Listener {
    Listener(port: port, pid: 10, command: "node", project: project, app: app)
}
private func site(_ title: String?) -> Site { Site(title: title, icon: nil) }

@Test func readsTailscaleAddresses() throws {
    let json = """
    {"TCP":{"443":{"HTTPS":true},"8080":{"HTTP":true},"10000":{"HTTPS":true},"22":{"TCPForward":"127.0.0.1:22"}},
     "Web":{"mac.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:3000"},"/docs":{"Path":"/tmp/docs"}}},
            "mac.ts.net:8080":{"Handlers":{"/":{"Proxy":"https+insecure://localhost:8443"}}},
            "mac.ts.net:10000":{"Handlers":{"/":{"Proxy":"http://192.168.1.5:80"}}}},
     "AllowFunnel":{"mac.ts.net:10000":true},
     "Foreground":{"abc":{"TCP":{"8452":{"HTTPS":true}},"Web":{"mac.ts.net:8452":{"Handlers":{"/":{"Proxy":"http://localhost:5000"}}}}}}}
    """
    let found = try ServeConfig.parse(Data(json.utf8))
    #expect(found.map(\.url) == ["https://mac.ts.net/", "https://mac.ts.net/docs", "http://mac.ts.net:8080/", "https://mac.ts.net:8452/", "https://mac.ts.net:10000/"])
    #expect(found.map(\.backendPort) == [3000, nil, 8443, 5000, nil])
    #expect(found.map(\.isPublic) == [false, false, false, false, true])
    #expect(try ServeConfig.parse(Data("{}".utf8)).isEmpty)
}

@Test func readsListeningPorts() {
    let text = "p10\ncnode\nf3\nn127.0.0.1:3000\nf4\nn[::1]:3000\np11\ncSpotify\nf1\nn*:7000\nn[fd7a:115c:a1e0::1]:54174\n"
    let found = Listeners.parse(text)
    #expect(found.map(\.port) == [3000, 7000, 54174])
    #expect(found.map(\.pid) == [10, 11, 11])
    #expect(found.map(\.command) == ["node", "Spotify", "Spotify"])
}

@Test func namesTheProjectFolder() {
    #expect(Listeners.projectName("/Users/me/Documents/my-site/dist", home: home) == "my-site")
    #expect(Listeners.projectName("/Users/me/Documents/photo album", home: home) == "photo album")
    #expect(Listeners.projectName("/Users/me/.notes/app", home: home) == "notes")
    #expect(Listeners.projectName("--config=/Users/me/Library/Application Support/Site/a.conf", home: home) == "Site")
    #expect(Listeners.projectName("/Users/me/server.js", home: home) == nil)
    #expect(Listeners.projectName("/", home: home) == nil)
    #expect(Listeners.appName("/Applications/Figma.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper") == "Figma")
    #expect(Listeners.appName("/Applications/Docker.app/Contents/MacOS/com.docker.backend") == nil)
    #expect(Listeners.appName("/opt/homebrew/bin/node") == nil)
    #expect(Listeners.appName("/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python") == nil)
}

@Test func readsTitleAndIcon() {
    #expect(HTML.title("<title>\n A &amp; B &#8212; C&#x27;s </title>") == "A & B — C's")
    #expect(HTML.title("<title></title>") == nil)
    #expect(HTML.iconAddress("<link rel='stylesheet' href='a.css'><link\n rel=\"shortcut icon\" href=\"/x.png?a=1&amp;b=2\">") == "/x.png?a=1&b=2")
    #expect(HTML.iconAddress(#"<link rel="icon" href="data:image/svg+xml,<svg xmlns='http://w3.org'></svg>" />"#) == "data:image/svg+xml,<svg xmlns='http://w3.org'></svg>")
    #expect(HTML.iconAddress(#"<link rel="mask-icon" href="/m.svg">"#) == nil)
    #expect(HTML.inlineData("data:image/svg+xml,%3Csvg stroke='%23ea3129'/%3E") == Data("<svg stroke='#ea3129'/>".utf8))
    #expect(HTML.inlineData("data:image/svg+xml,<svg width='100%'/>") == Data("<svg width='100%'/>".utf8))
    #expect(HTML.inlineData("data:image/png;base64,AAEC") == Data([0, 1, 2]))
}

@Test func joinsTheTwoAddressesOfAPage() {
    let pages = Pages.build(
        addresses: [address(8447, to: 3210), address(10000, to: 8178, isPublic: true), address(8446, to: 8178), address(8448, to: 4380)],
        listeners: [listener(3210, "Gallery"), listener(8178, "site"), listener(5173, "my-site"), listener(5432, "db"), listener(60000, "scratch"), listener(7001, app: "Spotify")],
        sites: [3210: site("Gallery"), 8178: site("Home"), 5173: site(nil), 60000: site("Scratch"), 7001: site("x")], memory: Memory())
    let byID = Dictionary(uniqueKeysWithValues: pages.map { ($0.id, $0) })
    #expect(byID["port:3210"]?.links.map(\.url) == ["https://mac.tail1.ts.net:8447/", "http://localhost:3210/"])
    #expect(byID["port:8178"]?.links.map(\.kind) == [.tailscale, .everyone, .local])
    #expect(byID["port:5173"]?.group == .local)
    #expect(byID["port:5173"]?.title == "my-site")
    #expect(byID["port:5432"] == nil, "a port without a web page is not listed")
    #expect(byID["port:60000"]?.note == .temporary)
    #expect(byID["port:7001"]?.note == .app("Spotify"))
    // Served by Tailscale, but its program is not running: still listed, without a localhost link.
    #expect(byID["port:4380"]?.isRunning == false)
    #expect(byID["port:4380"]?.links.map(\.kind) == [.tailscale])
}

@Test func remembersNamesAndHidden() {
    var memory = Memory()
    memory.names["tail:https://mac.tail1.ts.net:8447/"] = "我的圖"
    memory.titles["tail:https://mac.tail1.ts.net:8448/"] = "問卷"
    memory.hidden = ["local:5173:my-site"]
    let pages = Pages.build(addresses: [address(8447, to: 3210), address(8448, to: 4380)], listeners: [listener(3210), listener(5173, "my-site")],
                            sites: [3210: site("Gallery"), 5173: site("Home")], memory: memory)
    #expect(pages.map(\.title) == ["Home", "我的圖", "問卷"])
    #expect(pages.first?.note == .hidden)
}

@Test func tellsOnlyWhatIsNew() {
    var memory = Memory()
    let a = address(8447, to: 3210), b = address(8452, to: 5000), web = listener(3210, "Gallery"), dev = listener(5173, "my-site")
    // Tailscale has not answered yet: do not decide what is new.
    #expect(Pages.takeNew(addresses: nil, listeners: [web], settled: [], memory: &memory).isEmpty)
    #expect(memory.seen == nil)
    #expect(Pages.takeNew(addresses: [a], listeners: [web], settled: [], memory: &memory).isEmpty)
    #expect(Pages.takeNew(addresses: [a, b], listeners: [web], settled: [], memory: &memory) == ["tail:\(b.url)"])
    #expect(Pages.takeNew(addresses: [a, b], listeners: [web], settled: [], memory: &memory).isEmpty)
    // Tailscale stops answering, then comes back: nothing is new.
    #expect(Pages.takeNew(addresses: nil, listeners: [web], settled: [], memory: &memory).isEmpty)
    #expect(Pages.takeNew(addresses: [a, b], listeners: [web], settled: [], memory: &memory).isEmpty)
    // Taken down and put back is new again; a localhost page that restarts is not.
    #expect(Pages.takeNew(addresses: [a], listeners: [web], settled: [], memory: &memory).isEmpty)
    #expect(Pages.takeNew(addresses: [a, b], listeners: [web], settled: [Pages.localKey(dev)], memory: &memory) == ["tail:\(b.url)", "local:5173:my-site"])
    #expect(Pages.takeNew(addresses: [a, b], listeners: [], settled: [], memory: &memory).isEmpty)
    #expect(Pages.takeNew(addresses: [a, b], listeners: [dev], settled: [Pages.localKey(dev)], memory: &memory).isEmpty)
}

@Test func knowsWhatCanBeClosed() {
    #expect(listener(5173, "my-site").canBeStopped)
    #expect(!listener(7001, app: "Spotify").canBeStopped, "closing it would quit the whole app")
    #expect(!Listener(port: 8080, pid: 9, command: "com.docker.backend", project: nil, app: nil, container: "Docker").canBeStopped)
    #expect(!Listener(port: 8080, pid: 0, command: "", project: nil, app: nil).canBeStopped)
    #expect(Listeners.containerApp("/Applications/Docker.app/Contents/MacOS/com.docker.backend") == "Docker")
    #expect(Listeners.containerApp("/opt/homebrew/bin/node") == nil)
    // A server and the helpers it started all wait on the same port.
    let text = "p10\ncnode\nn127.0.0.1:3000\np12\ncnode\nn[::1]:3000\np11\ncSpotify\nn*:7000\nn*:30001\npx\nn*:3000\n"
    #expect(Listeners.holders(of: 3000, in: text) == [10, 12])
    #expect(Listeners.holders(of: 7000, in: text) == [11])
    #expect(Listeners.holders(of: 4000, in: text).isEmpty)
}

/// Starts a real program that waits on a port. `deaf` makes it ignore a polite request to quit.
/// It keeps waiting after a visit (-k): a running copy of the app may come and ask for its front page.
private func startListening(deaf: Bool = false) async throws -> (program: Process, port: Int) {
    let port = Int.random(in: 20000..<40000), program = Process()
    program.executableURL = URL(fileURLWithPath: "/bin/sh")
    program.arguments = ["-c", (deaf ? "trap '' TERM; " : "") + "exec /usr/bin/nc -lk 127.0.0.1 \(port) >/dev/null 2>&1"]
    try program.run()
    for _ in 0..<40 where await Listeners.holders(of: port)?.contains(program.processIdentifier) != true {
        try await Task.sleep(for: .milliseconds(100))
    }
    return (program, port)
}

@Test func closesTheProgramOnAPort() async throws {
    let (program, port) = try await startListening()
    // The port belongs to another program than the one the user saw: leave it alone.
    #expect(await Listeners.stop(port: port, expecting: program.processIdentifier + 1) == .changed)
    #expect(program.isRunning)
    #expect(await Listeners.stop(port: port, expecting: program.processIdentifier) == .stopped)
    program.waitUntilExit()
    #expect(program.terminationReason == .uncaughtSignal)

    let (deaf, other) = try await startListening(deaf: true)
    #expect(await Listeners.stop(port: other, expecting: deaf.processIdentifier, patience: 1) == .stillRunning)
    #expect(deaf.isRunning)
    #expect(await Listeners.stop(port: other, expecting: deaf.processIdentifier, force: true) == .stopped)
    deaf.waitUntilExit()
}

@Test func tellsTailscaleWhatToChange() throws {
    let json = """
    {"TCP":{"443":{"HTTPS":true},"80":{"HTTP":true},"10000":{"HTTPS":true}},
     "Web":{"mac.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:3000"},"/docs":{"Path":"/tmp/docs"}}},
            "mac.ts.net:80":{"Handlers":{"/":{"Text":"hi"}}},
            "mac.ts.net:10000":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:8178"}}}},
     "AllowFunnel":{"mac.ts.net:10000":true},
     "Foreground":{"abc":{"TCP":{"8452":{"HTTPS":true}},"Web":{"mac.ts.net:8452":{"Handlers":{"/":{"Proxy":"http://localhost:5000"}}}}}}}
    """
    let all = try ServeConfig.parse(Data(json.utf8))
    let byURL = Dictionary(uniqueKeysWithValues: all.map { ($0.url, $0) })
    let page = try #require(byURL["https://mac.ts.net/"]), docs = try #require(byURL["https://mac.ts.net/docs"])
    let text = try #require(byURL["http://mac.ts.net/"]), open = try #require(byURL["https://mac.ts.net:10000/"])
    let running = try #require(byURL["https://mac.ts.net:8452/"])

    #expect(ServeChange.remove(page) == ["serve", "--https=443", "off"])
    #expect(ServeChange.remove(docs) == ["serve", "--https=443", "--set-path=/docs", "off"])
    #expect(ServeChange.remove(text) == ["serve", "--http=80", "off"])
    #expect(ServeChange.remove(open) == ["funnel", "--https=10000", "off"])
    #expect(ServeChange.add(page, port: 9000) == ["serve", "--bg", "--https=9000", "http://127.0.0.1:3000"])
    #expect(ServeChange.add(docs, port: 9000) == ["serve", "--bg", "--https=9000", "--set-path=/docs", "/tmp/docs"])
    #expect(ServeChange.add(text, port: 8080) == ["serve", "--bg", "--http=8080", "text:hi"])
    #expect(ServeChange.add(open, port: 8443) == ["funnel", "--bg", "--https=8443", "http://127.0.0.1:8178"])
    #expect(ServeChange.url(page, port: 9000) == "https://mac.ts.net:9000/")
    #expect(ServeChange.url(open, port: 443) == "https://mac.ts.net/")
    #expect(ServeChange.url(docs, port: 9000) == "https://mac.ts.net:9000/docs")
    // An address that a running command holds is that command's to take down.
    #expect(running.isForeground)
    #expect(ServeChange.remove(running) == nil)
    #expect(ServeChange.add(running, port: 9000) == nil)

    #expect(ServeChange.problem(moving: page, to: 9000, among: all) == nil)
    #expect(ServeChange.problem(moving: page, to: 10000, among: all) == .taken, "it would replace the other page without a word")
    #expect(ServeChange.problem(moving: page, to: 70000, among: all) == .outOfRange)
    #expect(ServeChange.problem(moving: page, to: 0, among: all) == .outOfRange)
    #expect(ServeChange.problem(moving: open, to: 9000, among: all) == .notForPublic)
    #expect(ServeChange.problem(moving: open, to: 8443, among: all) == nil)
}

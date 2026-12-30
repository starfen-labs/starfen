import Testing
import StarfenKit

@Suite struct LogLineTests {
    private typealias Part = LogLine.Part

    @Test func whatEveryLineHasIsFaint() {
        let line = LogLine(#"::1 - - [28/Dec/2026 16:37:28] "GET /site/map.html HTTP/1.1" 200 -"#)
        #expect(line.parts == [Part("::1 - - [28/Dec/2026 16:37:28] ", .faint), Part("\"GET "), Part("/site/map.html", .path), Part(" HTTP/1.1\" 200 -")])
        #expect(LogLine("2026-12-28T16:37:28.120Z ready").parts == [Part("2026-12-28T16:37:28.120Z ", .faint), Part("ready")])
        // What says something before a time is no such beginning, and a time alone is all there is.
        #expect(LogLine("Began at 16:37:28 today").parts == [Part("Began at 16:37:28 today")])
        #expect(LogLine("16:37:28").parts == [Part("16:37:28")])
    }

    @Test func whatWentWrongStandsOut() {
        #expect(LogLine(#""GET /a HTTP/1.1" 404 -"#).parts.contains(Part("404", .bad)))
        #expect(LogLine(#""GET /a HTTP/1.1" 304 -"#).parts.allSatisfy { $0.kind != .bad })
        #expect(LogLine("Error: no space left").parts == [Part("Error: no space left", .bad)])
        #expect(LogLine("0 errors").parts == [Part("0 errors")])
    }

    @Test func anAddressCanBeOpened() {
        let here = "http://localhost:4321/"
        #expect(LogLine("Local: \(here)").parts == [Part("Local: "), Part(here, .link(here))])
        #expect(LogLine("1/2 done").parts == [Part("1/2 done")] && LogLine("").parts.isEmpty)
    }

    @Test(arguments: [
        ("python3 -m http.server 4500", "python3 -m http.server 4500"),
        ("cd ~/trip/site && PORT=4500 npm run dev 2>&1 &", "npm run dev"),
        ("cd \"/a b/c\"; /usr/bin/python3 -m http.server", "python3 -m http.server"),
        ("export A='1 2'; nohup ./tools/serve.sh --all", "serve.sh --all"),
        ("cd ~/trip", "cd ~/trip"),
    ])
    func aCommandIsCalledByWhatItRuns(whole: String, name: String) {
        let task = SideTask(id: "b1", title: whole, detail: "", status: .inProgress)
        #expect(task.name == name && task.whole == whole)
        // What its agent says of it is better.
        let told = SideTask(id: "b1", title: "Serves the site", detail: "", status: .inProgress, command: whole)
        #expect(told.name == "Serves the site" && told.whole == whole)
    }
}

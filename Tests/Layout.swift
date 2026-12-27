// Offscreen checks using the same WebKit and bundled resources as the Mac app.
import AppKit
import WebKit
import SQLite3

@main @MainActor
final class Layout: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    static let runner = Layout()
    var web: WKWebView!
    var saved = "{}"
    var openedThreads = [String]()
    private let fixture = URL(fileURLWithPath:".build",isDirectory:true).absoluteURL
        .appendingPathComponent(UUID().uuidString)
    private lazy var flight = FlightBridge(home:fixture.path,repository:"sample/project")
    static func main() {
        let app = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.userContentController.add(runner, name: "dashboard")
        config.userContentController.addScriptMessageHandler(runner.flight,contentWorld:.page,name:"flight")
        runner.web = WKWebView(frame: NSRect(x:0, y:0, width:1280, height:800), configuration: config)
        runner.web.navigationDelegate = runner
        let url = URL(fileURLWithPath: ".build/Usage Dashboard.app/Contents/Resources/index.html")
        runner.web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        DispatchQueue.main.asyncAfter(deadline:.now()+120) { print("Layout check timed out"); exit(1) }
        app.run()
    }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String:String], let value = body["value"] else { return }
        if body["action"] == "save" { saved = value }
        if body["action"] == "threadLink" { openedThreads.append(value) }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { do { try await check() } catch { print(error); exit(1) } }
    }
    // Exercise the shipped WebKit request/reply path before any usage or
    // review delivery. A direct receiveFlight fixture cannot catch a blocked read.
    private func checkFlightBridge() async throws {
        let directory = fixture.appendingPathComponent(".t3/userdata")
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        var db: OpaquePointer?
        precondition(sqlite3_open(directory.appendingPathComponent("statev2.sqlite").path,&db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        func sql(_ query: String) {
            precondition(sqlite3_exec(db,query,nil,nil,nil) == SQLITE_OK, String(cString:sqlite3_errmsg(db)))
        }
        let root = fixture.path.replacingOccurrences(of:"'",with:"''")+"/project"
        let url = "https://github.com/sample/project/pull/7"
        sql("""
            CREATE TABLE projection_projects(project_id,workspace_root,deleted_at,archived_at);
            CREATE TABLE orchestration_v2_projection_threads(project_id,thread_id,updated_at,payload_json,deleted_at,archived_at);
            INSERT INTO projection_projects VALUES ('p','\(root)',NULL,NULL);
            INSERT INTO orchestration_v2_projection_threads VALUES ('p','a','now',
              '{"pullRequests":[{"url":"\(url)","repository":"sample/project","host":"github.com","number":7,
              "snapshot":{"title":"Cold start","state":"open","baseBranch":"main","headBranch":"test"}}]}',NULL,NULL);
            """)
        let key = try await web.callAsyncJavaScript("""
            document.getElementById("flightTab").click();
            const ready = () => document.querySelector("#flight [data-tab=direct]");
            const deadline = Date.now()+8000;
            while (!ready() && Date.now()<deadline) await new Promise(resolve=>setTimeout(resolve,30));
            if (!ready() || document.querySelectorAll("#flight .flightCard").length !== 3)
                throw new Error("Cold In Flight click did not render");
            ready().click();
            if (!document.querySelector("#flight").innerText.includes("Cold start")) throw new Error("Missing cold PR");
            return document.querySelector("#flight [data-link]").dataset.link;
            """,arguments:[:],in:nil,contentWorld:.page) as? String
        precondition(flight.links[key ?? ""]?.absoluteString == url)
        sql("UPDATE orchestration_v2_projection_threads SET payload_json=replace(payload_json,'Cold start','Updated')")
        web.frame.size = NSSize(width:1800,height:1169)
        _ = try await web.callAsyncJavaScript("""
            await window.refreshFlight();
            const panel = document.getElementById("flight");
            if (!panel.innerText.includes("Updated")) throw new Error("Manual project refresh stalled");
            for (const id of ["usageTab","flightTab","reviewsTab","flightTab"]) document.getElementById(id).click();
            await window.refreshFlight();
            if (panel.hidden || !panel.innerText.includes("Updated")) throw new Error("Lost project view after switch");
            const receive = window.receiveFlight;
            window.receiveFlight = () => { throw new Error("Synthetic render failure"); };
            await window.refreshFlight();
            window.receiveFlight = receive;
            const retry = panel.querySelector("[data-retry]");
            if (!retry) throw new Error("Missing project retry");
            retry.click();
            await window.refreshFlight();
            if (!panel.innerText.includes("Updated")) throw new Error("Retry failed");
            panel.querySelector("[data-tab=staging]").click();
            document.getElementById("usageTab").click();
            """,arguments:[:],in:nil,contentWorld:.page)
        print("Native In Flight startup, independent links, refresh, switching and retry passed")
    }

    func check() async throws {
        try await checkFlightBridge()
        let now = Date()
        let iso = ISO8601DateFormatter()
        func provider(_ id: String, _ driver: String, _ name: String, _ plan: String, _ windows: [(String,Double,Int)]) -> [String:Any] {
            var limits: [String:Any] = ["checkedAt":iso.string(from:now),
                "windows":windows.map { (label, used, mins) -> [String:Any] in
                    ["id":label, "label":label, "usedPercent":used, "windowDurationMins":mins,
                     "resetsAt":iso.string(from: now.addingTimeInterval(Double(mins) * 32))]
                }]
            if driver == "codex" { limits["resetCredits"] = ["availableCount":1] }
            return ["driver":driver, "instanceId":id, "state":"ready", "plan":plan, "displayName":name, "usageLimits":limits]
        }
        let google = [("Gemini Models · 5-hour",100.0,300), ("Gemini Models · Weekly",81.0,10080),
                      ("Claude and GPT models · 5-hour",0.0,300), ("Claude and GPT models · Weekly",0.0,10080)]
        let regular = [("Session",2.0,300),("Weekly",24.0,10080)]
        var providers = [
            provider("codex","codex","Codex","ChatGPT Business Premium Subscription",[("Weekly",3,10080)]),
            provider("antigravity","antigravity","Antigravity","Google account",google),
            provider("claudeAgent","claudeAgent","Claude","Claude Team Subscription",regular + [("Weekly · Fable",23,10080)])]
        for (width,height) in [(1280,800),(1366,768),(2560,1440),(1280,720),(1920,1080),(1024,600),(820,680),(520,660)] {
            if width == 1366 {
                providers.append(provider("ag2","antigravity","Work Antigravity","Google account",google))
                providers.append(provider("cx2","codex","Personal OpenAI","ChatGPT Pro",regular))
            }
            web.frame.size = NSSize(width:width, height:height)
            let data = String(decoding: try JSONSerialization.data(withJSONObject: providers), as: UTF8.self)
            let payload: [String:Any] = ["data":data,"settings":saved,"screen":"test","screens":[],"failed":false]
            do {
                let result: Any? = try await web.callAsyncJavaScript("""
                window.receive(payload);
                const sample = {title:"Dashboard usage and refresh",model:"gpt-6.3-astra",running:true,threadKey:"t:sample",
                    tokens:{input:1850000,cached:1420000,output:7600},turn:92100,minuteTokens:{input:22000,output:1150},costPerMinute:1.257,totalCost:82.719};
                const threads = [sample,{...sample,title:"Compare search performance",threadKey:"t:details",model:"claude-opus-5-5",costPerMinute:null,totalCost:null},
                    {...sample,title:"Analyze streaming results",threadKey:null,model:"gpt-6.2-sol",minuteTokens:{input:5000,output:400},costPerMinute:.0003}];
                const provider = JSON.parse(payload.data).find(p => p.driver === 'claudeAgent');
                const limits = provider.usageLimits;
                const windows = limits.windows.map(w => ({instance:provider.instanceId,id:w.id,reset:w.resetsAt,
                    checked:limits.checkedAt,threads:["Build <b>test</b>","Design a compact switch for subscription rates","Analysis of cached input and recent output by model","Review","Regression"].map(
                        (title,i) => ({title, tokens:[45,20,15,12,8][i],cost:[15,23,30,10,5][i]}))}));
                const update = rows => window.receiveThreads(JSON.stringify({rows,windows}));
                update(threads);
                const bar = () => document.querySelector(".Work .track.attributed");
                const list = () => [...bar().querySelectorAll(".shareEntry")];
                if (!bar() || list().length !== 4 || !list()[0].textContent.includes('Build <b>test</b>') ||
                    list()[0].querySelector("span").querySelector("b") || !list()[3].textContent.includes("Other (2)") ||
                    bar().querySelector(".segments").style.width !== "2%" || !bar().querySelector(".fill"))
                    throw new Error("Remaining bar breakdown");
                for (const track of document.querySelectorAll(".attributed")) {
                    track.dispatchEvent(new Event("pointerover",{bubbles:true}));
                    const tip = track.querySelector(".shareTip");
                    tip.style.display = "block";
                    const box = tip.getBoundingClientRect();
                    if (innerWidth >= 776 && (box.top < 0 || box.bottom > innerHeight || box.right > innerWidth))
                        throw new Error("Tip clipped at " + innerWidth + " x " + innerHeight);
                    tip.style.display = "";
                }
                const cards = document.querySelectorAll('.threadCard');
                if (cards.length !== 3 || !cards[0].innerText.includes('1.9M total')) throw new Error("Thread total");
                if (innerWidth >= 1024 && document.querySelector('#threadCards').scrollWidth > document.querySelector('#threadCards').clientWidth + 1)
                    throw new Error('Thread cards clipped at ' + innerWidth);
                const speed = () => document.querySelector(".threadCard .speed").textContent;
                const split = () => [...document.querySelectorAll(".threadCard:first-child .flow b")].map(b=>b.textContent).join(",");
                if (!speed().includes('23.2K') || split() !== '22K,1.2K') throw new Error("Token rates");
                document.querySelector('#threadStrip [data-rate="cost"]').click();
                update(threads);
                const costs = [...document.querySelectorAll('.threadCard .speed')].map(b=>b.textContent);
                if (document.querySelector('dialog[open]') || !costs[0].includes('$1.26') || !costs[1].includes('—') ||
                    !costs[2].includes('<$0.01') || split() !== '22K,1.2K') throw new Error("Cost rates " + costs);
                if (!document.querySelector('.threadCard .sum').textContent.includes('$82.72 total') ||
                    !list()[0].textContent.includes("Analysis") || !list()[3].textContent.includes("$15.00"))
                    throw new Error("Total cost or ranked cost breakdown");
                const cardName = document.querySelector(".threadCard .threadName");
                cardName.click();
                document.querySelector("#threadCards").onclick({target:cardName,isTrusted:true});
                if (document.querySelector("#threadDetails").open) throw new Error("Linked card opened usage details");
                document.querySelector("#showThreads").click();
                const details = document.querySelector("#threadDetails");
                if (!details.open || details.querySelector('#threadRows .costColumn').textContent !== '$82.72' || !details.querySelector('[title="1,857,600 tokens"]')) throw new Error('Thread details');
                const linkedTitle = details.querySelector('button.threadName[data-thread-key="t:details"]');
                linkedTitle.click();
                details.querySelector("#threadRows").onclick({target:linkedTitle,isTrusted:true});
                if (details.querySelector('.speed').textContent !== '$1.26' || !details.querySelector('[title="22,000 tokens"]') ||
                    !details.querySelector('[title="1,150 tokens"]')) throw new Error("Cost dialog");
                details.querySelector('[data-rate="tokens"]').click();
                if (details.querySelector('.speed').textContent !== '23.2K' || !speed().includes('23.2K')) throw new Error("Mode sync");
                update([{...sample,title:'<b>Check</b>',running:false,minuteTokens:null,costPerMinute:null}]);
                if (!details.open || details.querySelector('.threadName').textContent !== '<b>Check</b>' ||
                    document.querySelector('#threadCount').textContent !== 'Recent') throw new Error('Thread update');
                details.querySelector('[data-close]').click();
                window.receiveThreads("null");
                if (!document.querySelector('.noThreads')) throw new Error('Missing database');
                update(threads);
                let count = 0;
                const board = document.querySelector("#board");
                const nextPage = document.querySelector("#nextQuota");
                const previousPage = document.querySelector("#previousQuota");
                while (!previousPage.disabled) previousPage.click();
                while (true) {
                    count += board.querySelectorAll(".track").length;
                    for (const card of board.querySelectorAll("article")) {
                        if (card.getBoundingClientRect().bottom > board.getBoundingClientRect().bottom)
                            throw new Error("Quota card exceeds page");
                    }
                    if (nextPage.disabled) break;
                    nextPage.click();
                }
                while (!previousPage.disabled) previousPage.click();
                if (count !== expected) throw new Error('Wrong limit count ' + count);
                document.querySelector('#used').click();
                if (bar().querySelector(".fill") || bar().querySelector(".segments").style.left !== "0px" ||
                    bar().querySelectorAll(".segment").length !== 4) throw new Error("Used bar shares");
                if (document.querySelector('.line strong').textContent !== '2%') throw new Error('Toggle failed');
                document.querySelector('#remaining').click();
                document.querySelector('#settings').click();
                if (!document.querySelector('#accounts').open) throw new Error('Missing account settings');
                const personal = document.querySelector('#personal-google');
                const work = document.querySelector('#work-google');
                if (personal.value !== 'antigravity') throw new Error('Wrong personal mapping');
                work.value = personal.value;
                work.dispatchEvent(new Event('change', {bubbles:true}));
                if (personal.value !== '') throw new Error('Duplicate assignment');
                document.querySelector('#accounts [data-close]').click();
                if (document.body.scrollWidth > innerWidth || document.body.scrollHeight > innerHeight + 1)
                    throw new Error('Overflow at ' + innerWidth + 'x' + innerHeight + ' (' + document.body.scrollHeight + ')');
                if (innerWidth === 1280 && innerHeight === 800) {
                    const track = document.querySelectorAll(".attributed")[1];
                    track.dispatchEvent(new Event("pointerover",{bubbles:true}));
                    track.querySelector(".shareTip").style.display = "block";
                }
                const review = {projectID:"one",project:"<em>Project</em>",id:"test",thread:"Local thread",
                    threadKey:"t:test",repo:"org/repo",number:7,state:"open",draft:"1",checks:"passing",title:"Example"};
                const pulls = [review,{...review,id:"second"},{...review,projectID:"two",project:"Another"},{...review,number:8,state:"merged"},
                    {...review,number:8}, {...review,number:9,decision:"changes-requested"}];
                if (innerWidth === 1280 && innerHeight === 800) {
                    const stored = [[JSON.stringify(["thread","one","test"]),{role:"owner",reason:"Saved plan approval"}]];
                    window.receiveReviews(JSON.stringify({threads:[review]}), JSON.stringify(stored));
                    if (document.querySelector("#reviewsTab").textContent !== "Reviews · 1")
                        throw new Error("Saved project decision missing");
                    document.querySelector("#reviews [data-edit]").click();
                    document.querySelector("#clearReview").click();
                }
                window.receiveReviews(JSON.stringify({requests:Array.from({length:25},(_,requestID)=>({...review,requestID,kind:"user_input"})),pulls,threads:[review]}));
                document.querySelector("#reviewsTab").click();
                const panel = document.querySelector("#reviews");
                const activity = innerWidth < 900 ? panel : panel.querySelector(".activityPane .reviewList");
                if (panel.hidden || panel.querySelector("em,a") || panel.querySelectorAll(".reviewRow").length !== 28 ||
                    panel.querySelectorAll(".reviewGroup").length !== 3 || !panel.textContent.includes("3 open PRs") ||
                    !panel.textContent.includes("Review unavailable") || !panel.textContent.includes("Changes requested") ||
                    !panel.textContent.includes("Input requested") || !panel.querySelector("details") ||
                    panel.scrollWidth > panel.clientWidth || activity.scrollHeight <= activity.clientHeight)
                    throw new Error("Review grouping, escaping or scrolling failed");
                activity.scrollTop = 100;
                if (!activity.scrollTop || window.scrollY || document.body.scrollHeight > innerHeight+1)
                    throw new Error("Review overflow");
                const badge = () => document.querySelector("#reviewsTab").textContent;
                if (badge() !== "Reviews") throw new Error("Pending requests or PRs counted as owner gates");
                const handoff = {...review,rule:"AGENTS.md § Plan",decision:"Approve <em>plan</em>?",key:"plan"};
                window.receiveReviews(JSON.stringify({gates:[handoff],threads:[review],requests:[],pulls:[]}));
                if (badge() !== "Reviews · 1" || !panel.textContent.includes(handoff.decision) ||
                    !panel.textContent.includes(handoff.rule) || panel.querySelector("em,[data-edit]") ||
                    !panel.querySelector('[data-key="t:test"]')) throw new Error("Agent handoff not shown safely");
                const samplePR = {...review,host:"github.com",draft:"0",decision:"review-required",base:"main"};
                const gateData = {requests:[{...review,kind:"command",requestID:"abc"}],threads:[review],
                    pulls:[{...samplePR,number:293},{...samplePR,number:293,projectID:"two",project:"Other"},
                        {...samplePR,number:292,base:"epic"},{...samplePR,number:300,base:"epic"},
                        {...samplePR,number:234,draft:"1"}]};
                window.receiveReviews(JSON.stringify(gateData));
                if (badge() !== "Reviews") throw new Error("Review required implied owner responsibility");
                const button = number => [...panel.querySelectorAll("[data-edit]")].find(b =>
                    b.closest(".reviewRow").textContent.includes("#" + number));
                const assign = (target,role,reason) => {
                    target.click();
                    document.querySelector("#reviewRole").value = role;
                    document.querySelector("#reviewReason").value = reason;
                    document.querySelector("#reviewForm").requestSubmit();
                };
                assign(button(292),"agent","Epic fixes");
                assign(button(300),"agent","Independent review");
                assign(button(234),"optional","Playtest");
                if (badge() !== "Reviews" || !panel.textContent.includes("Agent reviews") ||
                    !panel.textContent.includes("Optional feedback")) throw new Error("Agent or optional work counted");
                assign(button(293),"owner","Explicit <em>merge</em> ask");
                if (badge() !== "Reviews · 1" || panel.querySelector("em") ||
                    !panel.textContent.includes("Explicit <em>merge</em> ask")) throw new Error("Project scope or reason");
                panel.querySelector("#addReview").click();
                const search = document.querySelector("#reviewFilter");
                search.value = "no matching title";
                search.oninput();
                if (document.querySelector("#reviewThread").value) throw new Error("Thread filter ignored");
                search.value = "LOCAL";
                search.oninput();
                if (!document.querySelector("#reviewThread").value) throw new Error("Thread filter lost match");
                document.querySelector("#reviewEditor").close();
                assign(panel.querySelector("#addReview"),"owner","Plan approval");
                if (badge() !== "Reviews · 2") throw new Error("Standalone plan decision");
                panel.querySelector("[data-edit]").click();
                document.querySelector("#clearReview").click();
                if (badge() !== "Reviews · 1") throw new Error("Clear thread decision");
                gateData.pulls[0].state = "merged";
                window.receiveReviews(JSON.stringify(gateData));
                if (badge() !== "Reviews" || panel.textContent.includes("Explicit <em>merge</em> ask"))
                    throw new Error("Merged PR remained actionable");
                gateData.pulls[0].state = "open";
                window.receiveReviews(JSON.stringify(gateData));
                button(293).click();
                document.querySelector("#clearReview").click();
                window.receiveReviews("{}");
                if (!panel.textContent.includes("PR cache unavailable")) throw new Error("Missing review warning");
                document.querySelector("#usageTab").click();
                if (!panel.hidden || document.body.scrollWidth > innerWidth) throw new Error("Usage tab overflow");
                return [innerWidth, innerHeight, document.body.scrollWidth, document.body.scrollHeight];
                """,arguments:["payload":payload,"expected":providers.count == 3 ? 8 : 14],in:nil,contentWorld:.page)
                print(width,height,result ?? "no result")
            } catch { print(error as NSError); exit(1) }
            try await Task.sleep(for:.milliseconds(100))
            let config = WKSnapshotConfiguration()
            config.snapshotWidth = NSNumber(value:width)
            let image = try await web.takeSnapshot(configuration:config)
            let bitmap = NSBitmapImageRep(data:image.tiffRepresentation!)!
            try bitmap.representation(using:.png,properties:[:])!.write(to:
                URL(fileURLWithPath:".build/test-\(width)x\(height).png"))
            if [1280, 1920, 520].contains(width) {
                for state in ["empty","populated","long"] {
                    _ = try await web.callAsyncJavaScript("""
                        const ago = minutes => new Date(Date.now() - minutes * 60000).toISOString();
                        const source = {project:"Field Notes",projectID:"notes",thread:"Offline map sync",id:"offline",
                            threadKey:"t:offline",stamp:ago(14)};
                        const pull = {...source,repo:"studio/field-notes",number:42,pullKey:"p:demo",host:"github.com",
                            state:"open",title:"Cache trail maps for offline use",checks:"passing",decision:"review-required"};
                        let gates = [{...source,rule:"Release policy · Main branch approval",decision:"Merge offline maps into the main branch?",
                            pr:"studio/field-notes#42",pullKey:pull.pullKey},
                            {...source,project:"Night Garden",projectID:"garden",thread:"Moth flight study",threadKey:"t:moth",
                            stamp:ago(185),rule:"Art direction · Motion checkpoint",decision:"Approve the slower flight pattern for the next playtest?"}];
                        if (state === "long") gates = Array.from({length:20},(_,i)=>({...gates[i%2],
                            decision:"Approve the revised download limits for trail maps before we roll out offline access to the remaining regions?",
                            rule:"Release guidance · Regional storage allowances and low-bandwidth access · Phase " + (i+1),
                            thread:"Verify fallback behavior for maps downloaded before the storage limit changed",
                            stamp:ago(14+i*65)}));
                        const sample = {threads:[source],gates:state==="empty"?[]:gates,
                            pulls:state==="empty"?[]:[pull,{...pull,number:292,projectID:"one",repo:"org/repo",pullKey:"p:second",
                                title:"Tune elevation markers",thread:"Hill shading",decision:"changes-requested",stamp:ago(1500)}],
                            requests:state==="empty"?[]:[{...source,kind:"permission",stamp:ago(35),thread:"Import trail photos"}]};
                        window.receiveReviews(JSON.stringify(sample));
                        document.querySelector("#reviewsTab").click();
                        const panel = document.querySelector("#reviews");
                        const lists = [...panel.querySelectorAll(".reviewList")];
                        panel.scrollTop = 0;
                        lists.forEach(list => list.scrollTop = 0);
                        if (panel.scrollWidth > panel.clientWidth || lists.some(list => list.scrollWidth > list.clientWidth + 1) ||
                            document.body.scrollHeight > innerHeight + 1 || window.scrollY)
                            throw new Error("Reviews clipped at " + innerWidth + " " + state);
                        if (state === "empty" && (!panel.textContent.includes("No decisions waiting") ||
                            panel.querySelector(".decision"))) throw new Error("Empty reviews");
                        if (state !== "empty" && (!panel.textContent.includes("Agent reviews") || !panel.textContent.includes("14m ago") ||
                            !panel.querySelector(".ownerPane [data-key='p:demo']"))) throw new Error("Decision metadata");
                        if (state === "long") {
                            const scroller = innerWidth < 900 ? panel : lists[0];
                            scroller.scrollTop = 200;
                            if (!scroller.scrollTop || lists[1].scrollTop || window.scrollY) throw new Error("Decision scrolling");
                            scroller.scrollTop = 0;
                        }
                        """, arguments:["state":state],in:nil,contentWorld:.page)
                    try await Task.sleep(for:.milliseconds(80))
                    let reviewConfig = WKSnapshotConfiguration()
                    reviewConfig.snapshotWidth = NSNumber(value:min(width,1152)/2)
                    let capture = try await web.takeSnapshot(configuration:reviewConfig)
                    let reviewImage = NSBitmapImageRep(data:capture.tiffRepresentation!)!
                    try reviewImage.representation(using:.png,properties:[:])!.write(to:
                        URL(fileURLWithPath:".build/reviews-\(state)-\(width)x\(height).png"))
                }
                _ = try await web.evaluateJavaScript("document.querySelector('#usageTab').click()")
            }
        }
        precondition(openedThreads == Array(repeating:["t:sample","t:details"],count:8).flatMap { $0 },
            "Thread links must send the selected key only on a trusted click")
        var ag = providers[1], openai = providers[0]
        ag["instanceId"] = "personal/test/antigravity"
        ag["remote"] = true
        openai["instanceId"] = "personal/test/codex"
        openai["remote"] = true
        openai["usageLimits"] = ["windows":[], "unavailable":["reason":"unsupported"]] as [String:Any]
        let remote = Array(providers.prefix(3)) + [ag,openai]
        let json = String(decoding:try JSONSerialization.data(withJSONObject:remote),as:UTF8.self)
        web.frame.size = NSSize(width:1280,height:800)
        _ = try await web.callAsyncJavaScript("""
            window.receive({personalMac:"test",snapshot:true,data:json,settings:"{}",screens:[]});
            const column = document.querySelector('.Personal');
            if (!column.textContent.includes("Codex CLI needed") ||
                !column.textContent.includes("Linked environment") || column.querySelectorAll(".track").length !== 4)
                throw new Error("Missing personal usage or account instructions");
            const ag = JSON.parse(json).find(p => p.remote && p.driver === "antigravity");
            const weekly = ag.usageLimits.windows[1];
            window.receiveThreads(JSON.stringify({rows:[],windows:[{instance:ag.instanceId,id:weekly.id,
                reset:weekly.resetsAt,checked:ag.usageLimits.checkedAt,
                coverage:{counted:3,partial:0,unavailable:4,unfinished:6},threads:[
                    {title:"First",tokens:80,cost:0.1},{title:"Second",tokens:40,cost:0.2}]}]}));
            document.querySelector('#threadStrip [data-rate="cost"]').click();
            const weeklyTrack = () => document.querySelectorAll(".Personal .track")[1];
            const tip = weeklyTrack().querySelector(".shareTip");
            if (!tip || !tip.textContent.includes("Est. USD") ||
                !tip.querySelector(".shareEntry").textContent.includes("Second") ||
                [...tip.querySelectorAll(".shareEntry b")].map(b => b.textContent).join(",") !== "$0.20,$0.10")
                throw new Error("Missing linked Antigravity per-thread prices");
            const verify = side => {
                const track = weeklyTrack();
                const quota = track.querySelector(".unattributed");
                if (!quota || quota.style.width !== "81%" || quota.style[side] !== "0px" ||
                    quota.querySelector(".segment") || track.querySelectorAll(".cachedSplit .segment").length !== 2 ||
                    !track.getAttribute("aria-label").includes("Unattributed usage") ||
                    !track.textContent.includes("4 unavailable · 6 unfinished"))
                    throw new Error("Thread shares must stay separate from quota");
            };
            verify("right");
            if (!tip.querySelector(".cachedTotal").textContent.includes("$0.30") ||
                !document.querySelector(".Personal .track .quotaNote") ||
                !document.querySelector(".Personal .track").textContent.includes("No matching thread totals") ||
                document.querySelectorAll(".Personal .track")[2].querySelector(".unattributed"))
                throw new Error("Incorrect cache total or no-usage state");
            weeklyTrack().dispatchEvent(new Event("pointerover",{bubbles:true}));
            tip.style.display = "block";
            const bounds = tip.getBoundingClientRect();
            if (bounds.top < 0 || bounds.bottom > innerHeight || bounds.right > innerWidth)
                throw new Error("Clipped linked usage tip");
            document.querySelector('#used').click();
            document.querySelector('#threadStrip [data-rate="tokens"]').click();
            verify("left");
            if (!weeklyTrack().querySelector(".shareEntry").textContent.includes("First"))
                throw new Error("Token ranking failed");
            document.querySelector('#remaining').click();
            document.querySelector('.Personal button').click();
            if (document.querySelector("#personal-openai").options.length !== 2 ||
                !document.querySelector("#personal-openai").options[1].disabled)
                throw new Error("Wrong provider choices");
            """, arguments:["json":json],in:nil,contentWorld:.page)
        print("Linked environment view passed")
        _ = try await web.callAsyncJavaScript("""
            document.querySelector('#accounts [data-close]').click();
            const before = Date.now();
            const test = JSON.parse(json);
            const limits = test[0].usageLimits;
            limits.checkedAt = new Date(before - 899500).toISOString();
            limits.windows[0].resetsAt = new Date(before + 4300).toISOString();
            const payload = {personalMac:"test",snapshot:true,data:JSON.stringify(test),settings:"{}",screens:[]};
            window.receive(payload);
            const next = () => document.querySelector('#next b').textContent;
            const first = next();
            if (document.querySelector('.age.stale')) throw new Error("Stale too early");
            // Offscreen WebKit can coalesce timers under load. Wait for the
            // actual tick, still requiring both changes before the reset.
            while ((first === next() || !document.querySelector('.age.stale')) && Date.now() < before + 4000)
                await new Promise(resolve => setTimeout(resolve, 100));
            if (first === next() || !document.querySelector('.age.stale')) throw new Error("Live tick failed");
            const expired = () => document.querySelector('.expired')?.textContent.includes('Awaiting update');
            const deadline = before + 9500;
            while (!expired() && Date.now() < deadline) await new Promise(resolve => setTimeout(resolve, 100));
            if (!expired()) throw new Error('Reset did not expire');
            limits.checkedAt = new Date().toISOString();
            limits.windows[0].resetsAt = new Date(Date.now()+3600000).toISOString();
            limits.windows[0].usedPercent = 20;
            window.receive({...payload,data:JSON.stringify(test)});
            if (document.querySelector('.age.stale') || document.querySelector('.expired') ||
                !document.querySelector('.Work').textContent.includes('80%')) throw new Error("New reading missed");
            """, arguments:["json":json],in:nil,contentWorld:.page)
        print("Live clock, stale transition, reset and refresh passed")
        let configuredProviders = providers + [
            provider("claude-personal","claudeAgent","Claude Plus","Plus",regular),
            provider("claude-secondary","claudeAgent","Claude Max","Max",regular)
        ]
        let configurationData = String(decoding:try JSONSerialization.data(withJSONObject:configuredProviders),as:UTF8.self)
        _ = try await web.callAsyncJavaScript("""
            const payload = {data,settings:"{}",screens:[]};
            window.receive(payload);
            const choose = (selector, value) => {
                const menu = document.querySelector(selector);
                menu.value = value;
                menu.dispatchEvent(new Event("change", {bubbles:true}));
            };
            document.querySelector("#settings").click();
            document.querySelector('[data-remove="work-google"]').click();
            choose("#add-Personal", "claudeAgent");
            choose("#account-1", "claude-personal");
            choose("#add-Personal", "claudeAgent");
            choose("#account-2", "claude-secondary");
            document.querySelector("#rescan").click();
            window.receive(payload);
            if (document.querySelector("#account-2").value !== "claude-secondary")
                throw new Error("Rescan discarded draft selection");
            document.querySelector("#save").click();
            """, arguments:["data":configurationData],in:nil,contentWorld:.page)
        _ = try await web.callAsyncJavaScript("""
            const check = () => {
                const next = document.querySelector("#nextQuota");
                const previous = document.querySelector("#previousQuota");
                const names = [];
                while (!previous.disabled) previous.click();
                while (true) {
                    if (document.querySelector(".Work")?.textContent.includes("Antigravity"))
                        throw new Error("Removed Work account reappeared");
                    names.push(...[...document.querySelectorAll(".Personal .accountName")].map(node => node.textContent));
                    if (next.disabled) break;
                    next.click();
                }
                while (!previous.disabled) previous.click();
                if (names.join(",") !== "Claude Plus,Claude Max")
                    throw new Error("Unexpected accounts on the board");
            };
            check();
            settings = undefined;
            window.receive({data,settings:saved,screens:[]});
            check();
            document.querySelector("#settings").click();
            for (const button of [...document.querySelectorAll("fieldset:first-child [data-remove]")]) {
                document.querySelector('[data-remove="' + button.dataset.remove + '"]').click();
            }
            document.querySelector('#accounts [data-close]').click();
            check();
            if (!document.querySelector(".Work article")) throw new Error("Cancel removed Work cards");
            document.querySelector("#settings").click();
            document.querySelector('[data-remove-group="Work"]').click();
            document.querySelector('[data-remove-group="Personal"]').click();
            const addSection = (id, name) => {
                document.querySelector("#addSection").click();
                const input = document.querySelector("#name-section-" + id);
                input.value = name;
                input.dispatchEvent(new Event("input", {bubbles:true}));
            };
            addSection(1, "Studio <test>");
            const choose = (selector, value) => {
                const menu = document.querySelector(selector);
                menu.value = value;
                menu.dispatchEvent(new Event("change", {bubbles:true}));
            };
            choose("#add-section-1", "claudeAgent");
            choose("#account-3", "claude-personal");
            addSection(2, "Side projects");
            addSection(3, "Shared");
            document.querySelector("#save").click();
            """, arguments:["data":configurationData,"saved":saved],in:nil,contentWorld:.page)
        _ = try await web.callAsyncJavaScript("""
            settings = undefined;
            window.receive({data,settings:saved,screens:[]});
            const headings = [...document.querySelectorAll("#board h2")].map(node => node.textContent);
            if (headings.join(",") !== "Studio <test>,Side projects" ||
                !document.querySelector(".section-1 .track") || Object.keys(settings.assignments).length !== 1)
                throw new Error("Custom sections or their account assignments did not persist");
            document.querySelector("#nextQuota").click();
            if (document.querySelector("#board h2").textContent !== "Shared") throw new Error("Third section missing");
            document.querySelector("#previousQuota").click();
            const threads = document.querySelector("#threadStrip");
            if (threads.getBoundingClientRect().top < document.querySelector("#board").getBoundingClientRect().bottom - 1)
                throw new Error("Threads should stay below multiple sections");
            document.querySelector("#settings").click();
            for (const id of ["section-2", "section-3"]) {
                document.querySelector('[data-remove-group="' + id + '"]').click();
            }
            document.querySelector("#save").click();
            const section = document.querySelector("#board section").getBoundingClientRect();
            const panel = threads.getBoundingClientRect();
            if (threads.hidden || panel.left <= section.right || panel.top >= section.bottom ||
                getComputedStyle(document.querySelector("#threadCards")).flexDirection !== "column")
                throw new Error("Threads should stack beside the single section");
            const cardHeight = document.querySelector("#board article").getBoundingClientRect().height;
            const thread = {title:"Top-level coordinator", model:"Codex", running:true, activity:"agentsWorking"};
            window.receiveThreads(JSON.stringify({rows:Array.from({length:30}, () => thread)}));
            const list = document.querySelector("#threadCards");
            if (!list.querySelector(".model").textContent.includes("Delegated work") ||
                !document.querySelector("#threadCount").textContent.includes("30 active"))
                throw new Error("Coordinator activity missing from Threads");
            if (list.scrollHeight <= list.clientHeight || threads.getBoundingClientRect().bottom > innerHeight ||
                document.body.scrollHeight > innerHeight + 1)
                throw new Error("Only the Threads list should overflow");
            list.scrollTop = 100;
            if (list.scrollTop === 0 || window.scrollY !== 0 ||
                document.querySelector("#board article").getBoundingClientRect().height !== cardHeight)
                throw new Error("Thread scrolling changed the quota layout");
            document.querySelector("#showThreads").click();
            if (!document.querySelector("#threadDetails").open ||
                !document.querySelector("#threadRows .model").textContent.includes("Delegated work"))
                throw new Error("Side panel lost coordinator details");
            document.querySelector("#threadDetails").close();
            const test = JSON.parse(data);
            const claude = test.find(p => p.instanceId === "claude-personal");
            const [quotaWindow] = claude.usageLimits.windows;
            claude.usageLimits.windows = Array.from({length:30}, (_, index) =>
                ({...quotaWindow, id:"window-" + index, label:"Window " + index}));
            window.receive({data:JSON.stringify(test),screens:[]});
            const labels = [];
            const next = document.querySelector("#nextQuota");
            const previous = document.querySelector("#previousQuota");
            if (next.disabled) throw new Error("Oversize account never created a continuation page");
            while (true) {
                const card = document.querySelector("#board article");
                if (document.querySelector("#board h2").textContent !== "Studio <test>" ||
                    card.getBoundingClientRect().bottom > document.querySelector("#board").getBoundingClientRect().bottom)
                    throw new Error("Clipped continuation page");
                labels.push(...[...card.querySelectorAll(".label")].map(node => node.textContent));
                if (next.disabled) break;
                next.click();
            }
            if (labels.length !== 30 || new Set(labels).size !== 30) throw new Error("Quota windows were lost or repeated");
            while (!previous.disabled) previous.click();
            window.receive({data,screens:[]});
            """, arguments:["data":configurationData,"saved":saved],in:nil,contentWorld:.page)
        web.frame.size = NSSize(width:720,height:800)
        _ = try await web.callAsyncJavaScript("""
            const section = document.querySelector("#board section").getBoundingClientRect();
            const panel = document.querySelector("#threadStrip").getBoundingClientRect();
            if (panel.top < section.bottom || getComputedStyle(document.querySelector("#threadCards")).flexDirection !== "row")
                throw new Error("Threads should move below the section on narrow windows");
            document.querySelector("#settings").click();
            document.querySelector('[data-remove-group="section-1"]').click();
            document.querySelector("#save").click();
            if (document.querySelector("#board section") || !document.querySelector("#board button"))
                throw new Error("Empty dashboard cannot be configured");
            document.querySelector("#board button").click();
            if (!document.querySelector("#accounts").open) throw new Error("Empty dashboard editor did not open");
            document.querySelector("#accounts").close();
            """, arguments:[:],in:nil,contentWorld:.page)
        print("Account layout, saved settings and responsive Threads placement passed")
        let flightTest = try String(contentsOfFile:"Tests/FlightLayout.js",encoding:.utf8)
        let sizes = NSScreen.screens.map { $0.frame.size } + [
            NSSize(width:1280,height:720), NSSize(width:1440,height:900),
            NSSize(width:1920,height:1080), NSSize(width:520,height:440)]
        for size in sizes {
            web.frame.size = size
            _ = try await web.callAsyncJavaScript(flightTest,arguments:[:],in:nil,contentWorld:.page)
            print("In Flight pagination and keyboard checks passed",size)
        }
        web.frame.size = NSSize(width:1800,height:1169)
        _ = try await web.callAsyncJavaScript(flightTest,arguments:["sampleMode":true],in:nil,contentWorld:.page)
        let queueCapture = try await web.takeSnapshot(configuration:nil)
        let queueImage = NSBitmapImageRep(data:queueCapture.tiffRepresentation!)!
        try queueImage.representation(using:.png,properties:[:])!.write(to:
            URL(fileURLWithPath:".build/colab-queue-sample.png"))
        exit(0)
    }
}

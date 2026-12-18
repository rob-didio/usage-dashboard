// Offscreen checks using the same WebKit and bundled resources as the Mac app.
import AppKit
import WebKit

@main @MainActor
final class Layout: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
    static let runner = Layout()
    var web: WKWebView!
    var saved = "{}"
    static func main() {
        let app = NSApplication.shared
        let config = WKWebViewConfiguration()
        config.userContentController.add(runner, name: "dashboard")
        runner.web = WKWebView(frame: NSRect(x:0, y:0, width:1280, height:800), configuration: config)
        runner.web.navigationDelegate = runner
        let url = URL(fileURLWithPath: ".build/Usage Dashboard.app/Contents/Resources/index.html")
        runner.web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        DispatchQueue.main.asyncAfter(deadline:.now()+25) { print("Layout check timed out"); exit(1) }
        app.run()
    }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let body = message.body as? [String:String], body["action"] == "save" { saved = body["value"]! }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { do { try await check() } catch { print(error); exit(1) } }
    }
    func check() async throws {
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
            let payload: [String:Any] = ["data":data,"settings":saved,"screen":"test","screens":[],"fullscreen":false,"failed":false]
            do {
                let result: Any? = try await web.callAsyncJavaScript("""
                window.receive(payload);
                const sample = {title:"Dashboard usage and refresh",model:"gpt-6.3-astra",running:true,
                    tokens:{input:1850000,cached:1420000,output:7600},turn:92100,minuteTokens:{input:22000,output:1150},costPerMinute:1.257,totalCost:82.719};
                const threads = [sample,{...sample,title:"Compare search performance",model:"claude-opus-5-5",costPerMinute:null,totalCost:null},
                    {...sample,title:"Analyze streaming results",model:"gpt-6.2-sol",minuteTokens:{input:5000,output:400},costPerMinute:.0003}];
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
                document.querySelector('.threadCard').click();
                const details = document.querySelector("#threadDetails");
                if (!details.open || details.querySelector('#threadRows .costColumn').textContent !== '$82.72' || !details.querySelector('[title="1,857,600 tokens"]')) throw new Error('Thread details');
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
                const count = document.querySelectorAll('.track').length;
                if (count !== expected) throw new Error('Wrong limit count ' + count);
                document.querySelector('#used').click();
                if (bar().querySelector(".fill") || bar().querySelector(".segments").style.left !== "0px" ||
                    bar().querySelectorAll(".segment").length !== 4) throw new Error("Used bar shares");
                if (document.querySelector('.line strong').textContent !== '2%') throw new Error('Toggle failed');
                document.querySelector('#remaining').click();
                document.querySelector('#settings').click();
                if (!document.querySelector('dialog').open) throw new Error('Missing account settings');
                const personal = document.querySelector('#personal-google');
                const work = document.querySelector('#work-google');
                if (personal.value !== 'antigravity') throw new Error('Wrong personal mapping');
                work.value = personal.value;
                work.dispatchEvent(new Event('change', {bubbles:true}));
                if (personal.value !== '') throw new Error('Duplicate assignment');
                document.querySelector('[data-close]').click();
                if (document.body.scrollWidth > innerWidth || (innerWidth >= 776 && document.body.scrollHeight > innerHeight + 1))
                    throw new Error('Overflow at ' + innerWidth + 'x' + innerHeight + ' (' + document.body.scrollHeight + ')');
                if (innerWidth === 1280 && innerHeight === 800) {
                    const track = document.querySelectorAll(".attributed")[1];
                    track.dispatchEvent(new Event("pointerover",{bubbles:true}));
                    track.querySelector(".shareTip").style.display = "block";
                }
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
        }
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
            document.querySelector('[data-close]').click();
            const before = Date.now();
            const test = JSON.parse(json);
            const limits = test[0].usageLimits;
            limits.checkedAt = new Date(before - 899500).toISOString();
            limits.windows[0].resetsAt = new Date(before + 2300).toISOString();
            const payload = {personalMac:"test",snapshot:true,data:JSON.stringify(test),settings:"{}",screens:[]};
            window.receive(payload);
            const next = () => document.querySelector('#next b').textContent;
            const first = next();
            if (document.querySelector('.age.stale')) throw new Error("Stale too early");
            await new Promise(resolve => setTimeout(resolve, 1600));
            if (first === next() || !document.querySelector('.age.stale')) throw new Error("Live tick failed");
            await new Promise(resolve => setTimeout(resolve, 2000));
            if (!document.querySelector('.expired') || !document.querySelector('.expired').textContent.includes('Awaiting update'))
                throw new Error('Reset did not expire');
            limits.checkedAt = new Date().toISOString();
            limits.windows[0].resetsAt = new Date(Date.now()+3600000).toISOString();
            limits.windows[0].usedPercent = 20;
            window.receive({...payload,data:JSON.stringify(test)});
            if (document.querySelector('.age.stale') || document.querySelector('.expired') ||
                !document.querySelector('.Work').textContent.includes('80%')) throw new Error("New reading missed");
            """, arguments:["json":json],in:nil,contentWorld:.page)
        print("Live clock, stale transition, reset and refresh passed")
        exit(0)
    }
}

import Foundation

func testInFlight(_ directory: URL) throws {
    let home = directory.path, root = home+"/project", tree = home+"/linked"
    let pool = home+"/.local/share/project-colab"
    let sha = String(repeating:"a",count:40)
    let reader = InFlight(repository:"fixture/project",home:home)
    let pr = ["number":"7","projectID":"p","host":"github.com","repo":"fixture/project","state":"closed"]
    var input = Reviews.Snapshot()
    input.projects = ["p":root]
    input.roots = ["p":[tree,home+"/../other"]]
    input.branches = [tree:["feature/test"]]
    input.pulls = [pr,pr.merging(["state":"open"]) { _,new in new },
                   pr.merging(["repo":"fixture/other","number":"8"]) { _,new in new }]
    func read() -> InFlight.Snapshot { reader.read(input,now:1000) }
    let missing = read()
    precondition(missing.jobs.isEmpty && missing.metal == nil && !missing.poolAvailable)
    precondition(missing.pulls?.count == 1 && missing.pulls?.first?["state"] == "closed")

    let files = FileManager.default
    func write(_ path: String, _ value: Any, mode: Int = 0o600) throws {
        let url = URL(fileURLWithPath:path)
        try files.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONSerialization.data(withJSONObject:value).write(to:url,options:.atomic)
        try files.setAttributes([.posixPermissions:mode],ofItemAtPath:path)
    }
    let local = root+"/build/in-flight", linked = tree+"/build/in-flight"
    var metal: [String:Any] = ["schema":1,"updated":999.1,"main":sha,"checked":sha,"paused":true,"items":[]]
    try write(local+"/metal.json",metal)
    metal["paused"] = false
    try write(linked+"/metal.json",metal)
    precondition(read().metal?.paused == true)
    metal["updated"] = 999.2
    try write(linked+"/metal.json",metal)
    precondition(read().metal?.paused == false)
    metal["result"] = "Evidence:/private/path"
    try write(linked+"/metal.json",metal)
    precondition(read().metal?.paused == true)

    var job: [String:Any] = ["schema":1,"run":"test","preset":"make","target":"fixture","resource":"cpu",
        "state":"waiting","commit":sha,"snapshot":false,"updated":995.5,"started":900]
    try write(local+"/colab/test.json",job)
    job["updated"] = 996
    job["state"] = "running"
    try write(linked+"/colab/test.json",job)
    precondition(read().jobs.map(\.state) == ["running"])
    try write(linked+"/colab/test.json",job,mode:0o644)
    precondition(read().jobs.map(\.state) == ["waiting"] && read().incomplete)
    job["run"] = "unsafe"
    job["target"] = "command; argument"
    try write(linked+"/colab/unsafe.json",job)
    job["target"] = "fixture"
    try write(home+"/other.json",job)
    try files.createSymbolicLink(atPath:local+"/colab/unsafe.json",withDestinationPath:home+"/other.json")
    precondition(read().jobs.count == 1)

    let owner = "abcdef0123456789", lockPath = pool+"/alive/"+owner
    try write(lockPath,[:] as [String:String])
    let lock = LocalFile.openFile(lockPath)!
    let session = ["owner":owner,"preset":"make","hardware":"CPU","worktree":"linked","state":"busy","run":"legacy"]
    try write(pool+"/pool.json",["sessions":[session]])
    precondition(read().jobs.count == 1 && !read().poolAvailable)
    precondition(flock(lock.fileDescriptor,LOCK_EX | LOCK_NB) == 0)
    let confirmed = read()
    precondition(confirmed.jobs.count == 2 && confirmed.legacyBranches["legacy"] == "feature/test")
    try write(pool+"/pool.json",["sessions":[session.merging(["run":"test"]) { _,new in new }]])
    precondition(read().jobs.count == 1)
    try lock.close()

    // Only the test fixture builder uses Git. Exercise both loose and packed
    // storage, including a squash, a merge, and an ordinary tip with no PR.
    func git(_ args: String...) throws {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath:"/usr/bin/git")
        tool.currentDirectoryURL = URL(fileURLWithPath:root)
        tool.environment = ["HOME":home,"GIT_CONFIG_NOSYSTEM":"1","PATH":"/usr/bin:/bin"]
        tool.arguments = ["-c","user.email=fixture@example.invalid","-c","user.name=Fixture"] + args
        try tool.run()
        tool.waitUntilExit()
        precondition(tool.terminationStatus == 0)
    }
    try git("init","-q","-b","main")
    try git("commit","-q","--allow-empty","-m","First change (#1)")
    try git("checkout","-q","-b","side")
    try git("commit","-q","--allow-empty","-m","Side change (#2)")
    try git("checkout","-q","main")
    try git("merge","--no-ff","-q","side","-m","Merge pull request #3 from fixture/side")
    precondition(read().revisions.map(\.number) == [3,1])
    try git("commit","-q","--allow-empty","-m","Direct change")
    try git("gc","--quiet")
    precondition(read().revisions.map(\.number) == [nil,3,1])
    print("Private queue records, lock checks, fractional timestamps and first-parent history passed")
}

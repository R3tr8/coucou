import Foundation

// MARK: - CIState

enum CIState: String, Equatable {
    case pending, success, failure, unknown

    init(rawGitHub: String?) {
        guard let s = rawGitHub else { self = .unknown; return }
        switch s.uppercased() {
        case "PENDING", "EXPECTED": self = .pending
        case "SUCCESS":             self = .success
        case "ERROR", "FAILURE":    self = .failure
        default:                    self = .unknown
        }
    }
}

// MARK: - ReviewState

enum ReviewState: String, Equatable {
    case approved, changesRequested, pending, unknown

    init(rawGitHub: String?) {
        guard let s = rawGitHub else { self = .unknown; return }
        switch s.uppercased() {
        case "APPROVED":           self = .approved
        case "CHANGES_REQUESTED":  self = .changesRequested
        case "REVIEW_REQUIRED":    self = .pending
        default:                   self = .unknown
        }
    }
}

// MARK: - GitHubPR

struct GitHubPR: Equatable {
    var id: String      // "owner/repo#num"
    var title: String
    var url: String
    var repo: String
    var number: Int
    var isDraft: Bool
    var ci: CIState
    var review: ReviewState
    var headSha: String? = nil   // oid of last commit; nil if not fetched
    // Activity counters (my PRs only): totalCount of reviews / comments, and who wrote the latest one.
    var reviewCount: Int = 0
    var commentCount: Int = 0
    var lastReviewer: String? = nil
    var lastCommenter: String? = nil
}

// MARK: - GitHubRepoCI

struct GitHubRepoCI: Equatable {
    var repo: String
    var url: String
    var branch: String
    var ci: CIState
    var headSha: String? = nil   // oid of HEAD commit; nil if not fetched
}

// MARK: - GitHubDetailSection

enum GitHubDetailSection { case myPRs, toReview, teamPRs, mainCI, activity }

// MARK: - GitHubEvent

enum GitHubEvent: Equatable {
    case ciFailed(prId: String)
    case ciPassed(prId: String)
    case mainFailed(repo: String)
    case reviewRequested(prId: String)
    case prOpened(prId: String)
    case reviewReceived(prId: String, state: ReviewState)
    case prActivity(prId: String)   // new review or comment from someone else on one of my PRs
}

// MARK: - GitHubPulse

struct GitHubPulse: Equatable {
    var login: String
    var myPRs: [GitHubPR]
    var toReview: [GitHubPR]
    var mainCI: [GitHubRepoCI]
    var fetchedAt: Date
    /// Open PRs by other people on my repos and orgs (never includes `toReview`). Default keeps
    /// existing initialisers (DemoEngine…) compiling.
    var teamPRs: [GitHubPR] = []
    /// True only when the team search succeeded for this pulse; guards `.prOpened` against a
    /// failed or partial fetch flooding the island on the next good poll.
    var teamPRsLoaded: Bool = false
    /// Logins of the viewer's organizations, used to build the team-PR search.
    var orgLogins: [String] = []

    /// True when at least one PR CI or default-branch CI is pending — triggers 60 s poll cadence.
    var hasPending: Bool {
        myPRs.contains { $0.ci == .pending } ||
        mainCI.contains { $0.ci == .pending }
    }

    // MARK: - Parse

    static func parse(_ data: Data) -> GitHubPulse? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataNode = root["data"] as? [String: Any],
              let viewer = dataNode["viewer"] as? [String: Any] else { return nil }

        let login = viewer["login"] as? String ?? ""

        // My PRs
        var myPRs: [GitHubPR] = []
        if let prConn = viewer["pullRequests"] as? [String: Any],
           let nodes = prConn["nodes"] as? [[String: Any]] {
            var seenPR = Set<String>()
            for node in nodes {
                guard let number = node["number"] as? Int,
                      let title  = node["title"]  as? String,
                      let url    = node["url"]     as? String,
                      let repoNode = node["repository"] as? [String: Any],
                      let repo  = repoNode["nameWithOwner"] as? String else { continue }
                let id = "\(repo)#\(number)"
                guard seenPR.insert(id).inserted else { continue }   // skip duplicates
                let isDraft = node["isDraft"] as? Bool ?? false
                let reviewDecision = node["reviewDecision"] as? String
                let (ciRaw, headSha): (String?, String?) = {
                    guard let commits = node["commits"] as? [String: Any],
                          let cNodes = commits["nodes"] as? [[String: Any]],
                          let last = cNodes.last,
                          let commit = last["commit"] as? [String: Any] else { return (nil, nil) }
                    let rollup = commit["statusCheckRollup"] as? [String: Any]
                    return (rollup?["state"] as? String, commit["oid"] as? String)
                }()
                let (reviewCount, lastReviewer) = activity(node["reviews"])
                let (commentCount, lastCommenter) = activity(node["comments"])
                myPRs.append(GitHubPR(
                    id: id, title: title, url: url, repo: repo, number: number,
                    isDraft: isDraft, ci: CIState(rawGitHub: ciRaw),
                    review: ReviewState(rawGitHub: reviewDecision), headSha: headSha,
                    reviewCount: reviewCount, commentCount: commentCount,
                    lastReviewer: lastReviewer, lastCommenter: lastCommenter
                ))
            }
        }

        // Main CI for recently-pushed repos (client-side filter: skip archived)
        var mainCI: [GitHubRepoCI] = []
        if let repoConn = viewer["repositories"] as? [String: Any],
           let nodes = repoConn["nodes"] as? [[String: Any]] {
            for node in nodes {
                let isArchived = node["isArchived"] as? Bool ?? false
                if isArchived { continue }
                guard let repo     = node["nameWithOwner"] as? String,
                      let url      = node["url"] as? String,
                      let branchRef = node["defaultBranchRef"] as? [String: Any],
                      let branch   = branchRef["name"] as? String else { continue }
                let (ciRaw, headSha): (String?, String?) = {
                    guard let target = branchRef["target"] as? [String: Any] else { return (nil, nil) }
                    let rollup = target["statusCheckRollup"] as? [String: Any]
                    return (rollup?["state"] as? String, target["oid"] as? String)
                }()
                mainCI.append(GitHubRepoCI(repo: repo, url: url, branch: branch,
                                           ci: CIState(rawGitHub: ciRaw), headSha: headSha))
            }
        }

        // To review
        var toReview: [GitHubPR] = []
        if let searchResult = dataNode["reviewRequested"] as? [String: Any],
           let nodes = searchResult["nodes"] as? [[String: Any]] {
            var seenReview = Set<String>()
            for node in nodes {
                guard let number   = node["number"] as? Int,
                      let title    = node["title"]  as? String,
                      let url      = node["url"]    as? String,
                      let repoNode = node["repository"] as? [String: Any],
                      let repo     = repoNode["nameWithOwner"] as? String else { continue }
                let id = "\(repo)#\(number)"
                guard seenReview.insert(id).inserted else { continue }   // skip duplicates
                let isDraft = node["isDraft"] as? Bool ?? false
                toReview.append(GitHubPR(
                    id: id,
                    title: title,
                    url: url,
                    repo: repo,
                    number: number,
                    isDraft: isDraft,
                    ci: .unknown,
                    review: .pending
                ))
            }
        }

        var orgLogins: [String] = []
        if let orgConn = viewer["organizations"] as? [String: Any],
           let nodes = orgConn["nodes"] as? [[String: Any]] {
            orgLogins = nodes.compactMap { $0["login"] as? String }
        }

        return GitHubPulse(login: login, myPRs: myPRs, toReview: toReview,
                           mainCI: mainCI, fetchedAt: Date(), orgLogins: orgLogins)
    }

    /// `{ totalCount, nodes: [{ author: { login } }] }` → (count, latest author login).
    private static func activity(_ conn: Any?) -> (Int, String?) {
        guard let c = conn as? [String: Any] else { return (0, nil) }
        let count = c["totalCount"] as? Int ?? 0
        let author = ((c["nodes"] as? [[String: Any]])?.last?["author"] as? [String: Any])?["login"] as? String
        return (count, author)
    }

    /// Search owners for the team-PR query: the viewer's own login plus each organization.
    /// One entry per owner; the caller aliases one GraphQL search per entry (no OR assumed).
    static func teamSearchQualifiers(login: String, orgs: [String]) -> [String] {
        var q: [String] = []
        if !login.isEmpty { q.append("user:\(login)") }
        q.append(contentsOf: orgs.map { "org:\($0)" })
        return q
    }

    /// Parses the aliased team searches (`t0`, `t1`…). Returns nil when `data` is absent.
    /// PRs already in `toReview` and duplicates across searches are dropped.
    static func parseTeamPRs(_ data: Data, excluding reviewIds: Set<String>) -> [GitHubPR]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataNode = root["data"] as? [String: Any] else { return nil }
        var seen = reviewIds
        var result: [GitHubPR] = []
        for key in dataNode.keys.sorted() {
            guard let search = dataNode[key] as? [String: Any],
                  let nodes = search["nodes"] as? [[String: Any]] else { continue }
            for node in nodes {
                guard let number   = node["number"] as? Int,
                      let title    = node["title"]  as? String,
                      let url      = node["url"]    as? String,
                      let repoNode = node["repository"] as? [String: Any],
                      let repo     = repoNode["nameWithOwner"] as? String else { continue }
                let id = "\(repo)#\(number)"
                guard seen.insert(id).inserted else { continue }
                result.append(GitHubPR(id: id, title: title, url: url, repo: repo, number: number,
                                       isDraft: node["isDraft"] as? Bool ?? false,
                                       ci: .unknown, review: .pending))
            }
        }
        return result
    }

    // MARK: - Events

    /// Returns events comparing old → new. If old is nil (first poll after launch) returns empty — no
    /// alerts on initial load, only on subsequent changes.
    ///
    /// headSha logic (catches fast CIs missed between polls):
    /// - Same SHA (or both nil): classic transition rules apply.
    /// - Different SHA or PR/repo absent in old: fire immediately if CI is already done.
    ///   If still pending, nothing — next poll with the same SHA will catch the result.
    /// - Main CI: no "green" alert, only .mainFailed on new failure.
    static func events(old: GitHubPulse?, new: GitHubPulse) -> [GitHubEvent] {
        guard let old else { return [] }

        var result: [GitHubEvent] = []

        // PR CI transitions
        let oldPRmap = Dictionary(old.myPRs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for pr in new.myPRs {
            if let prev = oldPRmap[pr.id], prev.headSha == pr.headSha {
                // Same commit: classic state-transition rules
                if pr.ci == .failure && prev.ci != .failure {
                    result.append(.ciFailed(prId: pr.id))
                } else if pr.ci == .success && prev.ci == .pending {
                    result.append(.ciPassed(prId: pr.id))
                }
            } else {
                // New PR or new commit: alert if CI already finished
                if pr.ci == .success  { result.append(.ciPassed(prId: pr.id)) }
                else if pr.ci == .failure { result.append(.ciFailed(prId: pr.id)) }
                // pending → nothing; same-SHA rule catches it next poll
            }
        }

        // Default-branch CI
        let oldRepoMap = Dictionary(old.mainCI.map { ($0.repo, $0) }, uniquingKeysWith: { a, _ in a })
        for repo in new.mainCI {
            if let prev = oldRepoMap[repo.repo], prev.headSha == repo.headSha {
                // Same commit: classic rule (failure transition only)
                if repo.ci == .failure && prev.ci != .failure {
                    result.append(.mainFailed(repo: repo.repo))
                }
            } else {
                // New repo or new commit: only alert on failure (no "green" event for main)
                if repo.ci == .failure { result.append(.mainFailed(repo: repo.repo)) }
            }
        }

        // New review requests
        let oldReviewIds = Set(old.toReview.map { $0.id })
        for pr in new.toReview {
            if !oldReviewIds.contains(pr.id) {
                result.append(.reviewRequested(prId: pr.id))
            }
        }

        // New PRs opened by others. Skipped unless both polls loaded the team search, and for PRs
        // that were in my review queue (a dropped review request is not a new PR).
        if old.teamPRsLoaded && new.teamPRsLoaded {
            let known = Set(old.teamPRs.map { $0.id }).union(old.toReview.map { $0.id })
            for pr in new.teamPRs where !known.contains(pr.id) {
                result.append(.prOpened(prId: pr.id))
            }
        }

        // Reviews / comments received on my PRs (PR must exist in the old pulse).
        for pr in new.myPRs {
            guard let prev = oldPRmap[pr.id] else { continue }
            let decisionChanged = pr.review != prev.review &&
                (pr.review == .approved || pr.review == .changesRequested)
            if decisionChanged {
                result.append(.reviewReceived(prId: pr.id, state: pr.review))
                continue
            }
            let newReview  = pr.reviewCount  > prev.reviewCount  && pr.lastReviewer  != new.login
            let newComment = pr.commentCount > prev.commentCount && pr.lastCommenter != new.login
            if newReview || newComment { result.append(.prActivity(prId: pr.id)) }
        }

        return result
    }

    // MARK: - Staleness

    /// Pure predicate: true when fetchedAt is nil or older than maxAge seconds before now.
    static func isStale(fetchedAt: Date?, now: Date = Date(), maxAge: TimeInterval) -> Bool {
        guard let t = fetchedAt else { return true }
        return now.timeIntervalSince(t) > maxAge
    }
}

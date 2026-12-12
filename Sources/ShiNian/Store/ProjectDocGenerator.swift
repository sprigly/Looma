import Foundation

/// Rule-based (NO AI) project document generator.
///
/// Renders one deterministic Markdown document per project purely from local data
/// (project, tasks & timelines, source idea, linked documents). Output is stable for the
/// same input on the same day so the auto-sync never rewrites a document needlessly.
enum ProjectDocGenerator {
    static let userNotesHeading = "## 我的笔记"
    static let userNotesPlaceholder = "_在本节下方写的内容，自动更新时会原样保留。_"

    static func title(for project: Project) -> String {
        "\(project.name) · 项目文档"
    }

    struct Input {
        var project: Project
        var tasks: [TaskCard]
        var idea: Idea?
        var linkedDocuments: [MarkdownDocument]
        var columns: [KanbanColumnConfig]
        var now: Date = Date()
    }

    // MARK: - Formatting helpers

    private static let weekdays = ["日", "一", "二", "三", "四", "五", "六"]
    private static let columnOrder: [TaskColumnKind] = [.inProgress, .todo, .done]

    private static func icon(_ kind: TaskColumnKind) -> String {
        switch kind {
        case .todo: return "📋"
        case .inProgress: return "🔨"
        case .done: return "✅"
        }
    }

    private static func label(_ kind: TimelineEntryKind) -> String {
        switch kind {
        case .created: return "🆕 创建"
        case .statusChange: return "🔀 状态"
        case .note: return "📝 备注"
        case .followUpChange: return "⏰ 跟进"
        case .aiAction: return "🤖 AI 操作"
        }
    }

    private static func fmt(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .current
        f.dateFormat = pattern
        return f.string(from: date)
    }

    private static func weekday(_ date: Date) -> String {
        let w = Calendar.current.component(.weekday, from: date) // 1 = Sunday
        return "周" + weekdays[(w - 1) % 7]
    }

    private static func fullDate(_ date: Date?, time: Bool = false) -> String {
        guard let date else { return "—" }
        var s = "\(fmt(date, "yyyy-MM-dd"))（\(weekday(date))）"
        if time { s += " " + fmt(date, "HH:mm") }
        return s
    }

    /// Whole calendar days between two dates (local time zone).
    private static func dayDiff(_ from: Date, _ to: Date) -> Int {
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: from), to: cal.startOfDay(for: to)).day ?? 0
    }

    private static func bar(_ p: Double, width: Int = 20) -> String {
        let k = Int((p * Double(width)).rounded())
        return String(repeating: "█", count: k) + String(repeating: "░", count: max(0, width - k))
    }

    /// Escapes `|` so task titles never break Markdown tables.
    private static func cell(_ s: String) -> String {
        s.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ")
    }

    private static func oneLine(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Escapes HTML metacharacters inside `<details><summary>...</summary>` so titles like `<tool_call>` render cleanly.
    private static func summaryText(_ s: String) -> String {
        oneLine(s)
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// Time the task entered its current column = last status change, else creation time.
    private static func enteredColumnAt(_ task: TaskCard) -> Date {
        task.timeline.filter { $0.kind == .statusChange }.map(\.timestamp).max() ?? task.createdAt
    }

    /// Detects system-generated lifecycle / status transition boilerplate that must NOT pollute task remarks.
    static func isSystemLogMessage(_ raw: String) -> Bool {
        let s = oneLine(raw)
        if s.isEmpty { return true }
        let exactBoilerplate: Set<String> = [
            "设为等待中", "恢复正常推进", "取消等待中", "已清空跟进提醒日期",
            "待做", "进行中", "等待中", "已完成"
        ]
        if exactBoilerplate.contains(s) { return true }
        let prefixes = [
            "状态变更为",
            "创建任务并放入",
            "从「",
            "把「",
            "移入「",
            "已移入「",
            "已将列",
            "列已删除",
            "已清除跟进",
            "已清空跟进",
            "设置跟进日期",
            "跟进日期 →",
            "跟进日期已更新"
        ]
        return prefixes.contains { s.hasPrefix($0) }
    }

    /// Extracts the real human / AI remark from a timeline entry, returning `nil` for pure system status logs.
    static func substantiveRemark(for entry: TimelineEntry) -> String? {
        let content = oneLine(entry.content)
        let detail = entry.detail.map(oneLine) ?? ""
        switch entry.kind {
        case .note, .aiAction:
            if !isSystemLogMessage(content) { return content }
            if !isSystemLogMessage(detail) { return detail }
            return nil
        case .statusChange:
            // Status transitions themselves are system logs; only preserve a real custom note in `detail`.
            return !isSystemLogMessage(detail) ? detail : nil
        case .followUpChange, .created:
            // Preserve custom explanatory text written at creation / follow-up; drop system boilerplate.
            return !isSystemLogMessage(content) ? content : nil
        }
    }

    /// Latest substantive remark across user notes & AI progress notes (excluding system status logs).
    static func lastSubstantiveRemark(for task: TaskCard) -> String? {
        var best: (timestamp: Date, order: Int, text: String)? = nil
        // Timeline stores newest items earlier on equal timestamps, so preserve lower index on ties.
        for (idx, entry) in task.timeline.enumerated() {
            guard let text = substantiveRemark(for: entry) else { continue }
            if let cur = best {
                if entry.timestamp > cur.timestamp || (entry.timestamp == cur.timestamp && idx < cur.order) {
                    best = (entry.timestamp, idx, text)
                }
            } else {
                best = (entry.timestamp, idx, text)
            }
        }
        return best?.text
    }

    private static func targetColumnName(from content: String) -> String? {
        guard let open = content.firstIndex(of: "「"),
              let close = content[open...].firstIndex(of: "」") else { return nil }
        return String(content[content.index(after: open)..<close])
    }

    struct DocStats {
        var headings: [String] = []
        var checked: [String] = []
        var unchecked: [String] = []
        var charCount: Int = 0
    }

    static func docStats(_ text: String) -> DocStats {
        var st = DocStats()
        var inFence = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") { inFence.toggle(); continue }
            if inFence { continue }
            if line.hasPrefix("## ") || line.hasPrefix("### ") {
                st.headings.append(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces))
            }
            for prefix in ["- [x] ", "- [X] ", "* [x] ", "* [X] "] where line.hasPrefix(prefix) {
                st.checked.append(String(line.dropFirst(prefix.count)))
            }
            for prefix in ["- [ ] ", "* [ ] "] where line.hasPrefix(prefix) {
                st.unchecked.append(String(line.dropFirst(prefix.count)))
            }
        }
        st.charCount = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
        return st
    }

    /// Only the divider immediately after the generated checks can start the notes.
    /// A renamed heading must not make a second heading inside the notes the new boundary.
    static func existingHead(of content: String) -> String? {
        guard let checks = content.range(of: "## 7. 自动检查（规则判断）") else { return nil }
        var lines = content[checks.upperBound...].split(
            omittingEmptySubsequences: false, whereSeparator: \.isNewline
        ).makeIterator()
        while let line = lines.next() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("- ") { continue }
            guard trimmed == "---" else { return nil }
            while let heading = lines.next() {
                let text = heading.trimmingCharacters(in: .whitespaces)
                if text.isEmpty { continue }
                guard text == userNotesHeading else { return nil }
                return String(content[..<heading.endIndex])
            }
            break
        }
        return nil
    }

    static func userTail(of content: String) -> String? {
        guard let head = existingHead(of: content) else { return nil }
        return String(content.dropFirst(head.count))
    }

    static func compose(head: String, existing: String?) -> String {
        guard let existing else { return head + "\n\n" + userNotesPlaceholder + "\n" }
        guard let tail = userTail(of: existing) else { return existing }
        return head + tail
    }

    // MARK: - Render

    /// Renders the generated part, ending with the `## 我的笔记` heading line.
    static func renderHead(_ input: Input) -> String {
        let p = input.project
        let now = input.now
        let tasks = input.tasks
        let columns = columnOrder.compactMap { kind in input.columns.first { $0.kind == kind } }
        var byCol: [TaskColumnKind: [TaskCard]] = [:]
        for t in tasks { byCol[t.column, default: []].append(t) }
        let total = tasks.count
        let doneN = byCol[.done]?.count ?? 0
        let prog = total > 0 ? Double(doneN) / Double(total) : 0
        let events: [(Date, TaskCard, TimelineEntry)] = tasks.flatMap { t in t.timeline.map { ($0.timestamp, t, $0) } }
        let lastAct = (events.map(\.0) + [p.updatedAt]).max() ?? p.updatedAt
        let follow = tasks
            .filter { $0.column != .done && $0.followUpDate != nil }
            .map { ($0.followUpDate!, $0) }
            .sorted { $0.0 < $1.0 }
        let age = dayDiff(p.createdAt, now)

        var L: [String] = []
        func w(_ s: String = "") { L.append(s) }

        w("# \(title(for: p))")
        w()
        w("> ⚙️ 本文档由 Looma 根据项目数据**自动生成（不使用 AI）**，项目或任务有任何新增、修改、删除都会自动同步重写，只有末尾的「我的笔记」一节会保留。")
        var meta = ["分类：\(p.category.isEmpty ? "未分类" : p.category)"]
        if p.isPinned { meta.append("📌 已置顶") }
        meta.append(p.isArchived ? "🗄 已归档" : "进行中项目")
        meta.append("立项 \(fullDate(p.createdAt))")
        meta.append("数据截至 \(fullDate(lastAct, time: true))")
        w("> " + meta.joined(separator: " ・ "))
        w()

        // 1. 概述
        w("## 1. 项目概述")
        w()
        w("**简介：** \(p.summary.isEmpty ? "（未填写）" : oneLine(p.summary))")
        w()
        if let idea = input.idea {
            let tags = idea.tags.map { "#\($0)" }.joined(separator: " ")
            w("**来源想法：** 「\(oneLine(idea.content))」 \(tags)（记录于 \(fullDate(idea.createdAt))）")
            if !idea.notes.isEmpty {
                w()
                w("> 想法备注：\(oneLine(idea.notes))")
            }
            w()
        }
        w("**下次从这里继续：**")
        w()
        w("> \(p.resumeNote.isEmpty ? "（未填写）" : oneLine(p.resumeNote))")
        w()

        // 2. 状态总览
        w("## 2. 状态总览")
        w()
        w("`\(bar(prog))` **\(doneN) / \(total) 已完成（\(Int((prog * 100).rounded()))%）**")
        w()
        w("| 指标 | 数值 |")
        w("| --- | --- |")
        for column in columns {
            w("| \(icon(column.kind)) \(cell(column.title)) | \(byCol[column.kind]?.count ?? 0) |")
        }
        w("| 项目已进行 | \(age) 天 |")
        w("| 最近一次变动 | \(fullDate(lastAct, time: true))（\(dayDiff(lastAct, now)) 天前） |")
        if let first = follow.first {
            w("| 下次跟进 | \(fullDate(first.0, time: true)) · \(cell(first.1.title)) |")
        } else {
            w("| 下次跟进 | 无 |")
        }
        w("| 关联文档 | \(input.linkedDocuments.count) 篇 |")
        w()

        // 3. 按列清单
        w("## 3. 任务清单（按看板列）")
        w()
        for column in columns {
            let k = column.kind
            let list = (byCol[k] ?? []).sorted { $0.updatedAt > $1.updatedAt }
            w("### \(icon(k)) \(column.title)（\(list.count)）")
            w()
            if list.isEmpty {
                w("_暂无_")
                w()
                continue
            }
            if k == .done {
                w("| 完成日期 | 任务 | 用时 | 最后一条备注 |")
                w("| --- | --- | --- | --- |")
                for t in list {
                    let fin = enteredColumnAt(t)
                    let dur = dayDiff(t.createdAt, fin)
                    let lastNote = lastSubstantiveRemark(for: t)
                    w("| \(fmt(fin, "MM-dd")) | \(cell(t.title)) | \(dur) 天 | \(cell(lastNote ?? "—")) |")
                }
                w()
            } else {
                for t in list {
                    let stay = dayDiff(enteredColumnAt(t), now)
                    w("- **\(oneLine(t.title))**")
                    w("  - 创建 \(fullDate(t.createdAt)) ・ 已在此列 \(stay) 天")
                    if t.isWaiting { w("  - 推进状态：等待中") }
                    if t.isWaiting, !t.waitingReason.isEmpty {
                        w("  - 等待原因：\(oneLine(t.waitingReason))")
                    }
                    if let f = t.followUpDate {
                        let flag = f < now ? "🔴 已逾期" : "还有 \(dayDiff(now, f)) 天"
                        w("  - 跟进日期：\(fullDate(f, time: true))（\(flag)）")
                    }
                }
                w()
            }
        }

        // 4. 任务详情（仅保留实质备注与进展记录，过滤系统状态变更日志）
        w("## 4. 任务详情与备注记录")
        w()
        for column in columns {
            for t in (byCol[column.kind] ?? []).sorted(by: { $0.createdAt < $1.createdAt }) {
                w("<details><summary>\(icon(column.kind)) \(summaryText(t.title))</summary>")
                w()
                let remarkEntries = t.timeline
                    .sorted(by: { $0.timestamp < $1.timestamp })
                    .compactMap { e -> (TimelineEntry, String)? in
                        guard let text = substantiveRemark(for: e) else { return nil }
                        return (e, text)
                    }
                if remarkEntries.isEmpty {
                    w("- _暂无备注记录_")
                }
                for (e, text) in remarkEntries {
                    let showDetail = (e.kind == .followUpChange || e.kind == .aiAction)
                        && e.detail.map({ !oneLine($0).isEmpty && !isSystemLogMessage($0) }) == true
                    let det = showDetail ? " · \(oneLine(e.detail!))" : ""
                    let badge = e.kind == .statusChange ? "📝 备注" : label(e.kind)
                    w("- `\(fmt(e.timestamp, "MM-dd HH:mm"))` \(badge)：\(text)\(det)")
                }
                w()
                w("</details>")
                w()
            }
        }
        if tasks.isEmpty {
            w("_暂无任务_")
            w()
        }

        // 5. 项目时间线
        w("## 5. 项目时间线（按天汇总）")
        w()
        let cal = Calendar.current
        var days: [Date: [String]] = [:]
        func add(_ d: Date, _ s: String) {
            let key = cal.startOfDay(for: d)
            if !(days[key]?.contains(s) ?? false) { days[key, default: []].append(s) }
        }
        if let idea = input.idea { add(idea.createdAt, "💡 记录想法「\(oneLine(idea.content))」") }
        add(p.createdAt, "🚀 创建项目")
        for (d, t, e) in events.sorted(by: { $0.0 < $1.0 }) {
            switch e.kind {
            case .statusChange:
                add(d, "\(oneLine(t.title)) → \(targetColumnName(from: e.content) ?? oneLine(e.content))")
            case .created where !e.content.contains("转为项目"):
                add(d, "新建任务：\(oneLine(t.title))")
            default:
                break
            }
        }
        for d in days.keys.sorted() {
            w("- **\(fmt(d, "MM-dd"))**（\(weekday(d))）")
            for x in days[d] ?? [] { w("  - \(x)") }
        }
        w()

        // 6. 关联文档
        w("## 6. 关联文档")
        w()
        var docTodoCount = 0
        var deletedDocs: [String] = []
        if input.linkedDocuments.isEmpty {
            w("_暂无关联文档_")
            w()
        }
        for doc in input.linkedDocuments {
            if doc.isDeleted { deletedDocs.append(doc.title) }
            let st = docStats(doc.content)
            w("### 📄 《\(doc.title)》")
            w()
            w("- 状态：\(doc.isDeleted ? "🗑 在回收站" : "正常") ・ 最后修改 \(fullDate(doc.updatedAt)) ・ 约 \(st.charCount) 字")
            if !st.checked.isEmpty || !st.unchecked.isEmpty {
                w("- 清单进度：\(st.checked.count) / \(st.checked.count + st.unchecked.count) 已勾选")
            }
            if !st.headings.isEmpty {
                w("- 目录：" + st.headings.joined(separator: " / "))
            }
            for item in st.unchecked {
                w("  - [ ] \(item)")
                docTodoCount += 1
            }
            w()
        }

        // 7. 自动检查
        w("## 7. 自动检查（规则判断）")
        w()
        var issues: [String] = []
        for title in deletedDocs {
            issues.append("关联文档《\(title)》在回收站中，但仍关联在本项目上")
        }
        for (f, t) in follow where f < now {
            issues.append("「\(oneLine(t.title))」的跟进日期 \(fullDate(f)) 已逾期")
        }
        for t in tasks where t.isWaiting {
            if t.followUpDate == nil { issues.append("「\(oneLine(t.title))」处于等待中，但没有设置跟进日期") }
            if t.waitingReason.isEmpty { issues.append("「\(oneLine(t.title))」处于等待中，但没有填写等待原因") }
        }
        for t in byCol[.inProgress] ?? [] where !t.isWaiting {
            let idle = dayDiff(t.updatedAt, now)
            if idle >= 7 { issues.append("「\(oneLine(t.title))」进行中但已 \(idle) 天没有更新") }
        }
        if total > 0, doneN == total, !p.isArchived {
            issues.append("所有任务都已完成，可以考虑归档项目")
        }
        if p.resumeNote.isEmpty {
            issues.append("「下次从这里继续」未填写")
        } else if p.updatedAt < lastAct.addingTimeInterval(-3600) {
            issues.append("「下次从这里继续」在最近一次任务变动之前就没再更新过，内容可能已过时")
        }
        if docTodoCount > 0 {
            issues.append("关联文档里还有 \(docTodoCount) 项清单没勾选（见第 6 节），请核对是否已在看板完成")
        }
        if issues.isEmpty {
            w("- ✅ 未发现问题")
        } else {
            for x in issues { w("- ⚠️ \(x)") }
        }
        w()

        w("---")
        w()
        w(userNotesHeading)
        return L.joined(separator: "\n")
    }
}

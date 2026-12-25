import SwiftUI

/// 智能组卷：四种预设 + 可解释策略 + 可复现随机种子。
struct SmartPaperView: View {
    var preset: String = "balanced"
    var collectionId: String = ""
    var forceSource: String = ""
    @Environment(AppStore.self) private var store

    var body: some View {
        SmartPaperPage(store: store, preset: preset, collectionId: collectionId, forceSource: forceSource)
    }
}

@MainActor
@Observable
final class SmartPaperViewModel {
    let store: AppStore
    var preset = "balanced"
    var totalQuestions = 20
    var totalScore = 0.0
    var duration = 30
    /// practice / exam
    var mode = "practice"
    var difficulty: [String: Double] = ["easy": 0.3, "medium": 0.4, "hard": 0.3]
    var typeQuotas: [String: Double] = [:]
    var knowledgeWeights: [String: Double] = [:]
    var sources: Set<String> = ["bank"]
    var collectionId = ""
    var avoidRecentlyCorrect = true
    var seed = ""
    var run: BuiltPractice?
    var message = ""
    var busy = false
    @ObservationIgnored private var task: Task<Void, Never>?

    init(store: AppStore, preset: String, collectionId: String, forceSource: String) {
        self.store = store
        if !preset.isEmpty && preset != "custom" {
            applyPreset(preset)
        }
        if !collectionId.isEmpty {
            self.collectionId = collectionId
            self.sources = ["collection"]
            self.preset = "custom"
        }
        if !forceSource.isEmpty {
            self.sources = [forceSource]
            if forceSource == "collection" && !collectionId.isEmpty { self.collectionId = collectionId }
            self.preset = "custom"
        }
    }

    func applyPreset(_ name: String) {
        let p = SmartPaperBuilder.preset(name)
        preset = p.preset
        difficulty = p.difficulty
        sources = Set(p.sources)
        avoidRecentlyCorrect = p.avoidRecentlyCorrect
        if name == "exam" { mode = "exam" } else if name != "custom" { mode = "practice" }
    }

    var activeTypeQuotas: [String: Double] {
        typeQuotas.filter { $0.value > 0.000001 }
    }

    var strategy: SmartPaperStrategy {
        SmartPaperStrategy(preset: preset,
                           totalQuestions: max(1, totalQuestions),
                           totalScore: max(0, totalScore),
                           duration: max(5, duration),
                           mode: mode,
                           difficulty: difficulty,
                           typeQuotas: activeTypeQuotas,
                           knowledgeWeights: knowledgeWeights.filter { $0.value > 0 },
                           sources: Array(sources).sorted(),
                           collectionId: collectionId,
                           avoidRecentlyCorrect: avoidRecentlyCorrect,
                           seed: seed.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private func sourceLabel(_ s: String) -> String {
        switch s {
        case "bank": return "题库"
        case "wrong": return "错题"
        case "favorite": return "收藏"
        case "collection": return "专题"
        case "review": return "复习"
        default: return s
        }
    }

    func generate() {
        guard !busy else { return }
        // 专题来源空集给出明确反馈（015）。
        if sources == ["collection"] {
            if collectionId.isEmpty {
                message = "请先选择一个专题，或同时勾选题库 / 其他来源"
                return
            }
            if store.collectionRefs(collectionId).isEmpty {
                message = "所选专题里还没有题目，请先加入题目或更换专题"
                return
            }
        }
        busy = true
        message = ""
        let strat = strategy
        task?.cancel()
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            let res = await store.buildSmartPaperAsync(strategy: strat)
            guard !Task.isCancelled else { return }
            busy = false
            task = nil
            guard let res else {
                message = "当前条件下没有可用题目，请放宽来源或筛选"
                return
            }
            seed = res.strategy.seed
            run = res.practice
            let hitText = res.snapshot.sourceCounts.sorted { $0.key < $1.key }
                .map { sourceLabel($0.key) + " " + String($0.value) + " 题" }
                .joined(separator: " / ")
            message = "已生成 " + String(res.snapshot.selectedCount) + " 题（候选 "
                + String(res.snapshot.candidateCount) + " 题，种子 " + res.strategy.seed + "）"
                + (hitText.isEmpty ? "" : "\n各来源命中：" + hitText)
        }
    }
}

private struct SmartPaperPage: View {
    @State private var vm: SmartPaperViewModel
    @Environment(AppStore.self) private var store

    @MainActor
    init(store: AppStore, preset: String, collectionId: String, forceSource: String) {
        _vm = State(initialValue: SmartPaperViewModel(store: store, preset: preset,
                                                      collectionId: collectionId, forceSource: forceSource))
    }

    private let presetNames = ["balanced", "weak", "exam", "random", "custom"]
    private let sourceOptions: [(String, String)] = [
        ("bank", "题库"), ("wrong", "错题"), ("favorite", "收藏"), ("review", "复习"), ("collection", "专题")
    ]

    var body: some View {
        @Bindable var vm = vm
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                presetGroup
                scopeGroup
                quotaGroup
                knowledgeGroup
                settingGroup
                if !vm.message.isEmpty { GlassNote(text: vm.message, divider: false) }
                HStack {
                    Text("将按策略从候选题中抽取，不重复、不修改原题库").font(.caption2).foregroundColor(.secondary)
                    Spacer()
                    GlassSmallButton(title: vm.busy ? "生成中…" : "生成并开始", icon: "play.fill",
                                     prominent: true, disabled: vm.busy) { vm.generate() }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, TabBarMetrics.scrollClearance)
        }
        .pageBG()
        .navigationTitle("智能组卷")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $vm.run) { run in
            QuizView(paper: run.paper, mode: run.mode, source: run.source)
        }
    }

    private var presetGroup: some View {
        GlassGroup(title: "组卷模式") {
            GlassBlock(divider: false) {
                VStack(alignment: .leading, spacing: 8) {
                    GlassSegmented(values: presetNames, label: { name in
                        SmartPaperBuilder.presetLabel(name).replacingOccurrences(of: "练习", with: "")
                    }, selection: Binding(get: { vm.preset }, set: { value in
                        vm.preset = value
                        if value != "custom" { vm.applyPreset(value) }
                    }))
                    Text("均衡：按题型与难度均匀抽取；薄弱：提高错题与低正确率题占比；模拟：接近考试难度分布；随机：按条件随机抽题。").font(.caption2).foregroundColor(.secondary)
                }
            }
        }
    }

    private var scopeGroup: some View {
        GlassGroup(title: "题目来源") {
            GlassBlock(divider: vm.sources.contains("collection")) {
                FlowRow(spacing: 6, lineSpacing: 6) {
                    ForEach(sourceOptions, id: \.0) { opt in
                        GlassChip(text: opt.1, on: vm.sources.contains(opt.0)) {
                            if vm.sources.contains(opt.0) {
                                if vm.sources.count > 1 { vm.sources.remove(opt.0) }
                            } else { vm.sources.insert(opt.0) }
                            vm.preset = "custom"
                        }
                    }
                }
            }
            if vm.sources.contains("collection") {
                GlassBlock(divider: false) {
                    if store.activeCollections().isEmpty {
                        Text("还没有专题，可在专题夹中新建").font(.caption).foregroundColor(.secondary)
                    } else {
                        FlowRow(spacing: 6, lineSpacing: 6) {
                            ForEach(store.activeCollections()) { c in
                                GlassChip(text: c.name, on: vm.collectionId == c.id) { vm.collectionId = c.id }
                            }
                        }
                    }
                }
            }
        }
    }

    private var quotaGroup: some View {
        VStack(alignment: .leading, spacing: 10) {
            GlassGroup(title: "题量与分值") {
                GlassStepperRow(label: "题目数量", value: $vm.totalQuestions, range: 5...100, step: 5) { String($0) + " 题" }
                GlassStepperRow(label: "目标总分（0=原分值）", value: Binding(get: { Int(vm.totalScore) }, set: { vm.totalScore = Double($0) }),
                                range: 0...200, step: 5) { $0 == 0 ? "原分值" : String($0) + " 分" }
                GlassStepperRow(label: "建议时长", value: $vm.duration, range: 5...180, step: 5) { String($0) + " 分钟" }
                GlassBlock(divider: false) {
                    GlassSegmented(values: ["practice", "exam"], label: { $0 == "exam" ? "考试" : "练习" }, selection: $vm.mode)
                }
            }
            GlassGroup(title: "难度分布（自动归一）") {
                ForEach(["easy", "medium", "hard"], id: \.self) { key in
                    GlassStepperRow(label: StudyDifficulty.label(key),
                                    value: difficultyBinding(key),
                                    range: 0...100, step: 5,
                                    divider: key != "hard",
                                    text: { String($0) + "%" })
                }
            }
            GlassGroup(title: "题型配额（0 = 不限）") {
                ForEach(QType.allCases) { t in
                    GlassStepperRow(label: t.label,
                                    value: typeQuotaBinding(t),
                                    range: 0...100, step: 5,
                                    divider: t.rawValue != QType.allCases.last?.rawValue,
                                    text: { typeQuotaText($0) })
                }
            }
        }
    }

    private var knowledgeGroup: some View {
        Group {
            let kps = store.activeKnowledgePoints()
            if !kps.isEmpty {
                GlassGroup(title: "知识点权重（0 = 不侧重）") {
                    ForEach(kps) { kp in
                        GlassStepperRow(label: kp.name,
                                        value: Binding(get: { Int(vm.knowledgeWeights[kp.id] ?? 0) },
                                                       set: { v in
                                                           if v <= 0 { vm.knowledgeWeights.removeValue(forKey: kp.id) }
                                                           else { vm.knowledgeWeights[kp.id] = Double(v) }
                                                       }),
                                        range: 0...5, step: 1,
                                        divider: kp.id != kps.last?.id) { $0 == 0 ? "不侧重" : String($0) }
                    }
                }
            }
        }
    }

    private func difficultyBinding(_ key: String) -> Binding<Int> {
        Binding(get: { Int(((vm.difficulty[key] ?? 0) * 100).rounded()) },
                set: { vm.difficulty[key] = Double($0) / 100 })
    }

    private func typeQuotaBinding(_ t: QType) -> Binding<Int> {
        Binding(get: { Int(((vm.typeQuotas[t.rawValue] ?? 0) * 100).rounded()) },
                set: { v in
                    if v <= 0 { vm.typeQuotas.removeValue(forKey: t.rawValue) }
                    else { vm.typeQuotas[t.rawValue] = Double(v) / 100 }
                })
    }

    private func typeQuotaText(_ v: Int) -> String {
        v == 0 ? "不限" : String(v) + "%"
    }

    private var settingGroup: some View {
        GlassGroup(title: "高级设置") {
            GlassToggleRow(label: "避开最近答对的题（7 天内降低权重）", isOn: $vm.avoidRecentlyCorrect)
            GlassBlock(divider: false) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("随机种子（留空自动生成，同种子结果可复现）").font(.caption).foregroundColor(.secondary)
                    TextField("留空随机", text: $vm.seed).glassField(10)
                }
            }
        }
    }
}

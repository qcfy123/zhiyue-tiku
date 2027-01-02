import SwiftUI

/// 学习入口（1.7.0）：今日任务、错题重练、间隔复习、专项练习、智能组卷、学习报告、知识点掌握度、备考计划。
struct StudyHomeView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.pal) private var pal
    /// 自带 NavigationStack 的整页功能（复习 / 报告）用 sheet 呈现，避免嵌套导航栈。
    @State private var fullPage: StudyFullPage?

    private enum StudyFullPage: String, Identifiable {
        case review, report
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ZYPageHeader(title: "学习", subtitle: "今天该学什么、学得怎么样，都在这里")
                    statStrip
                    groupCard(title: "今日学习", rows: [
                        StudyRow(icon: "target", title: "每日计划", subtitle: "每日题量、时长与考试日期", badge: "", dest: .dailyPlan),
                        StudyRow(icon: "arrow.triangle.2.circlepath", title: "间隔复习", subtitle: "按遗忘曲线安排到期复习与复习历史", badge: String(store.study.reviewStates.count) + " 题", dest: .review),
                        StudyRow(icon: "exclamationmark.bubble", title: "错题本", subtitle: "筛选、批量操作、掌握状态与重练", badge: String(store.wrong.count) + " 条", dest: .wrong)
                    ])
                    groupCard(title: "练习与组卷", rows: [
                        StudyRow(icon: "slider.horizontal.3", title: "专项练习", subtitle: "按科目 / 试卷 / 题型 / 标签 / 难度组卷", badge: "", dest: .practiceBuilder),
                        StudyRow(icon: "wand.and.stars", title: "智能组卷", subtitle: "均衡 / 薄弱 / 模拟等策略", badge: "", dest: .smart),
                        StudyRow(icon: "star", title: "收藏练习", subtitle: "用收藏的题目直接开练", badge: "", dest: .favorite),
                        StudyRow(icon: "folder", title: "专题夹", subtitle: "自定义专题与题目归集", badge: String(store.activeCollections().count) + " 个", dest: .collections)
                    ])
                    groupCard(title: "结果与分析", rows: [
                        StudyRow(icon: "chart.bar.xaxis", title: "学习报告", subtitle: "答题记录、正确率与题型 / 知识点分析", badge: "", dest: .report),
                        StudyRow(icon: "clock.arrow.circlepath", title: "复习历史", subtitle: "每次复习的评价与间隔变化", badge: "", dest: .reviewHistory),
                        StudyRow(icon: "books.vertical", title: "知识点", subtitle: "知识点维护、关联题目与掌握度", badge: String(store.activeKnowledgePoints().count) + " 个", dest: .knowledge),
                        StudyRow(icon: "calendar", title: "备考计划", subtitle: "考试倒计时、阶段目标与策略", badge: String(store.examPlans.plans.count) + " 个", dest: .examPlans)
                    ])
                }
                .padding(.horizontal, ZY.pad)
                .padding(.top, 10)
                .padding(.bottom, TabBarMetrics.scrollClearance)
            }
            .zyScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("学习").font(.system(.headline, design: .serif).weight(.semibold))
                }
            }
            .sheet(item: $fullPage) { page in
                Group {
                    switch page {
                    case .review: ReviewHomeView()
                    case .report: ReportView()
                    }
                }
                .environment(\.flowBG, false)
            }
        }
    }

    private var statStrip: some View {
        HStack(spacing: 10) {
            ZYStat(value: String(store.unmastered), label: "未掌握错题", tone: .bad)
            ZYStat(value: String(store.study.reviewStates.count), label: "复习中", tone: .accent)
            ZYStat(value: String(store.activeCollections().count), label: "专题", tone: .ok)
            ZYStat(value: String(store.records.count), label: "答题记录", tone: .neutral)
        }
        .padding(14)
        .zyCard()
    }

    private struct StudyRow: Identifiable {
        let icon: String
        let title: String
        let subtitle: String
        let badge: String
        let dest: Destination

        var id: String { title }

        enum Destination {
            case dailyPlan, review, wrong, practiceBuilder, smart, favorite, collections
            case report, reviewHistory, knowledge, examPlans
        }
    }

    private func groupCard(title: String, rows: [StudyRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(ZY.sectionTitle).padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                if i > 0 { Divider().overlay(pal.line).padding(.leading, 60) }
                destination(row)
            }
            .padding(.bottom, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .zyCard()
    }

    @ViewBuilder
    private func destination(_ row: StudyRow) -> some View {
        switch row.dest {
        case .dailyPlan:
            NavigationLink { DailyPlanView() } label: { rowLabel(row) }.buttonStyle(.plain)
        case .review:
            Button { fullPage = .review } label: { rowLabel(row) }.buttonStyle(.plain)
        case .wrong:
            NavigationLink { WrongBookView() } label: { rowLabel(row) }.buttonStyle(.plain)
        case .practiceBuilder:
            NavigationLink { PracticeBuilderView() } label: { rowLabel(row) }.buttonStyle(.plain)
        case .smart:
            NavigationLink { SmartPaperView() } label: { rowLabel(row) }.buttonStyle(.plain)
        case .favorite:
            NavigationLink { SearchView(favoriteOnly: true, title: "收藏练习") } label: { rowLabel(row) }.buttonStyle(.plain)
        case .collections:
            NavigationLink { CollectionsView() } label: { rowLabel(row) }.buttonStyle(.plain)
        case .report:
            Button { fullPage = .report } label: { rowLabel(row) }.buttonStyle(.plain)
        case .reviewHistory:
            NavigationLink { ReviewHistoryView() } label: { rowLabel(row) }.buttonStyle(.plain)
        case .knowledge:
            NavigationLink { KnowledgeListView() } label: { rowLabel(row) }.buttonStyle(.plain)
        case .examPlans:
            NavigationLink { ExamPlanListView() } label: { rowLabel(row) }.buttonStyle(.plain)
        }
    }

    private func rowLabel(_ row: StudyRow) -> some View {
        ZYRowLabel(icon: row.icon, title: row.title, subtitle: row.subtitle, badge: row.badge)
    }
}

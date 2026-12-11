import Foundation

/// 一次 AI 讲解的上下文：题目 + 我的作答 + 展示用参考答案。
///
/// 练习页、成绩单、错题详情、AI 入口都用它发起「按题讲解」；自由会话不传上下文。
struct AIContext: Identifiable, Hashable {
    let id = UUID()
    var question: Question
    var userAnswer: String
    /// 头部小字：来源说明（「错题」「第 3 题」之类）。
    var label: String
    /// 展示用参考答案；留空则用题目自带的 answer。
    var answerText: String
}

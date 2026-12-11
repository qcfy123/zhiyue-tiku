import Foundation

/// 首次启动内置的演示题库，与网页版「示例题库」保持一致。
///
/// 三套卷子各管一件事：数据结构卷把五种题型都摆出来（让用户一眼看到题库支持什么），
/// 计算机网络卷是一份正常难度的摸底卷，C 语言卷专门演示编程题 + 内置解释器。
/// 这是用户看得见的种子数据：id、标题、时长、题目、选项、答案、分值、解析、标签都按网页版原样保留，
/// 改这里等于改用户手里的示例卷，别顺手「优化」文案。
enum SampleBank {
    static func papers() -> [Paper] {
        [
            Paper(id: "paper-ds-ch1", title: "数据结构 · 第一章综合测验", duration: 30,
                  summary: "覆盖时间复杂度、线性表、栈与队列，五种题型全含。",
                  questions: dataStructureQuestions),
            Paper(id: "paper-net-basic", title: "计算机网络 · 基础摸底", duration: 20,
                  summary: "分层模型、私有地址、UDP/TCP 特性与握手。",
                  questions: networkingQuestions),
            Paper(id: "paper-c-demo", title: "C 语言 · 编程题演示", duration: 25,
                  summary: "内置 C 解释器：编程题在代码窗口作答，右下角「测试运行」即时执行并定位错误行。",
                  questions: cQuestions)
        ]
    }

    // MARK: - 数据结构 · 第一章综合测验

    private static var dataStructureQuestions: [Question] {
        [
            Question(id: "d1", type: .single, question: "下列时间复杂度中，随 n 增长最快的是？",
                     options: ["O(log n)", "O(n)", "O(n log n)", "O(n²)"], answer: "D", score: 5,
                     explanation: "n² 的增长速度高于 n log n、n 与 log n。", tags: ["复杂度"]),
            Question(id: "d2", type: .single, question: "顺序表在第 i 个位置插入元素，平均需要移动多少个元素？",
                     options: ["n/2", "(n-1)/2", "n", "0"], answer: "A", score: 5,
                     explanation: "平均移动 n/2 个元素，时间复杂度 O(n)。", tags: ["线性表"]),
            Question(id: "d3", type: .multi, question: "以下属于线性结构的有？",
                     options: ["数组", "链表", "二叉树", "栈", "队列"], answer: "ABDE", score: 6,
                     explanation: "二叉树是树形（非线性）结构，其余均为线性结构。", tags: ["结构分类"]),
            Question(id: "d4", type: .judge, question: "队列是一种先进先出（FIFO）的线性表。",
                     answer: "true", score: 4, explanation: "正确。", tags: ["栈与队列"]),
            Question(id: "d5", type: .judge, question: "链式存储的随机访问性能优于顺序存储。",
                     answer: "false", score: 4, explanation: "错误，链表需顺序遍历才能定位。", tags: ["线性表"]),
            Question(id: "d6", type: .fill, question: "栈的两种基本操作是入栈和 ___ 。",
                     answer: "出栈|弹栈|pop", score: 4, explanation: "push / pop。", tags: ["栈与队列"]),
            Question(id: "d7", type: .fill, question: "长度为 n 的有序数组二分查找，最坏比较次数量级为 ___ 。",
                     answer: "log2n|log₂n|O(log n)", score: 4, explanation: "量级 log₂n。", tags: ["查找"]),
            Question(id: "d8", type: .shortAnswer, question: "简述二分查找（折半查找）的前提条件。",
                     answer: "有序|顺序存储|随机访问|线性表", score: 10,
                     explanation: "① 有序；② 顺序存储支持随机访问；③ 线性表。", tags: ["查找", "简答"])
        ]
    }

    // MARK: - 计算机网络 · 基础摸底

    private static var networkingQuestions: [Question] {
        [
            Question(id: "n1", type: .single, question: "TCP 协议工作在 OSI 参考模型的哪一层？",
                     options: ["数据链路层", "网络层", "传输层", "应用层"], answer: "C", score: 5,
                     explanation: "TCP/UDP 属传输层。", tags: ["体系结构"]),
            Question(id: "n2", type: .multi, question: "下列属于私有 IP 地址的有？",
                     options: ["10.0.0.1", "172.16.5.4", "192.168.1.1", "8.8.8.8"], answer: "ABC", score: 6,
                     explanation: "8.8.8.8 是公网地址。", tags: ["网络层"]),
            Question(id: "n3", type: .judge, question: "UDP 提供面向连接的、可靠的数据传输服务。",
                     answer: "false", score: 4, explanation: "UDP 无连接、不可靠。", tags: ["传输层"]),
            Question(id: "n4", type: .fill, question: "IP 地址 192.168.1.100/24 的子网掩码是 ___ 。",
                     answer: "255.255.255.0", score: 4, explanation: "/24 → 255.255.255.0。", tags: ["网络层"]),
            Question(id: "n5", type: .shortAnswer, question: "简述 TCP 三次握手的过程。",
                     answer: "SYN;SYN+ACK;ACK;连接请求;确认", score: 10,
                     explanation: "① 客户端 SYN；② 服务端 SYN+ACK；③ 客户端 ACK。", tags: ["传输层", "简答"])
        ]
    }

    // MARK: - C 语言 · 编程题演示

    /// 编程题的 options 借来放测试输入（c2 的 "3 4"）或留空串（c3），
    /// 作答区是代码编辑器，右下角「测试运行」会把这份输入喂给内置解释器。
    private static var cQuestions: [Question] {
        [
            Question(id: "c1", type: .single, question: "下面 C 代码片段的输出是？\n\nint a = 3, b = 4;\nprintf(\"%d\", a + b);",
                     options: ["7", "12", "34", "编译报错"], answer: "A", score: 5,
                     explanation: "a + b = 7，%d 按十进制整数输出。", tags: ["C基础"]),
            Question(id: "c2", type: .programming,
                     question: "编写完整 C 程序：从标准输入读入两个整数 a 和 b（空格分隔），输出它们的和。\n（测试运行时会把本题附带输入喂给你的程序）",
                     options: ["3 4"],
                     answer: "7",
                     score: 10,
                     explanation: "参考：\n#include <stdio.h>\nint main(void) {\n    int a, b;\n    scanf(\"%d %d\", &a, &b);\n    printf(\"%d\\n\", a + b);\n    return 0;\n}",
                     tags: ["C编程", "scanf"]),
            Question(id: "c3", type: .programming,
                     question: "编写 C 程序：输出斐波那契数列前 20 项，项与项之间用一个空格分隔。",
                     options: [""],
                     answer: "1 1 2 3 5 8 13 21",
                     score: 10,
                     explanation: "参考：循环累加 f0=1, f1=1，每次输出并滚动。",
                     tags: ["C编程", "循环"])
        ]
    }
}

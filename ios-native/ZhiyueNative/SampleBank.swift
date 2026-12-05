import Foundation

/// 首次启动内置的演示题库，与网页版「示例题库」保持一致。
enum SampleBank {
    static func papers() -> [Paper] {
        [dsPaper(), netPaper()]
    }

    private static func dsPaper() -> Paper {
        let qs: [Question] = [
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
        return Paper(id: "paper-ds-ch1", title: "数据结构 · 第一章综合测验", duration: 30,
                     summary: "覆盖时间复杂度、线性表、栈与队列，五种题型全含。", questions: qs)
    }

    private static func netPaper() -> Paper {
        let qs: [Question] = [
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
        return Paper(id: "paper-net-basic", title: "计算机网络 · 基础摸底", duration: 20,
                     summary: "分层模型、私有地址、UDP/TCP 特性与握手。", questions: qs)
    }
}

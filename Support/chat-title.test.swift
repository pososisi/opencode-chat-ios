import Foundation

@main struct ChatContextTitleTests {
    static func main() {
        let reply = "Всё хорошо, на связи! 🙂 Как у тебя?\n[[opened-title: Приветствие]]"
        precondition(ChatContextTitle.make(question: "Как оно?", answer: reply, completed: true) == "Приветствие")
        precondition(ChatContextTitle.stripping(from: reply) == "Всё хорошо, на связи! 🙂 Как у тебя?")
        precondition(ChatContextTitle.make(question: "Как оно?", answer: reply, completed: false) == nil)
        precondition(ChatContextTitle.make(question: "Как оно?", answer: "Всё хорошо!", completed: true) == nil)
        precondition(ChatContextTitle.make(question: "Как оно?", answer: reply, completed: true,
                                           nativeTitle: "Знакомство с агентом", nativePreview: "Как оно?") == "Знакомство с агентом")
        precondition(ChatContextTitle.make(question: "Как оно?", answer: reply, completed: true,
                                           nativeTitle: "Как оно?", nativePreview: "Как оно?") == "Приветствие")
        precondition(ChatContextTitle.make(question: "Как оно?", answer: "Ответ\n[[opened-title: Как оно?]]", completed: true) == nil)
        precondition(ChatContextTitle.make(question: "Как оно?", answer: "[[opened-title: Приветствие]]", completed: true) == nil)
        precondition(ChatContextTitle.marker(in: "Текст\n```\n[[opened-title: Фальшивый]]\n```") == nil)
        precondition(ChatContextTitle.marker(in: "Текст\n[[opened-title: Один]]\n[[opened-title: Два]]") == nil)
        precondition(ChatContextTitle.marker(in: "Ответ\n[[opened-title: https://evil.test]]") == nil)
        precondition(ChatContextTitle.stripping(from: "Ответ\n[[opened-title:") == "Ответ")
        precondition(ChatContextTitle.stripping(from: "Ответ [[opened-title: Мусор [[xtool-setup]]") == "Ответ ")
        precondition(ChatContextTitle.stripping(from: "  Normal\n\ntext  ") == "  Normal\n\ntext  ")
        precondition(ChatContextTitle.isNativeTitle("Вручную выбранное пользователем длинное название чата, которое сохраняется", preview: "Первый вопрос"))
        precondition(!ChatContextTitle.isNativeTitle("Как оно?", preview: "Как оно?"))
        precondition(!ChatContextTitle.isNativeTitle("Новый чат", preview: "Как оно?"))
        print("Chat contextual-title checks passed.")
    }
}

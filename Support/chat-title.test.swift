import Foundation

@main struct ChatContextTitleTests {
    private static func replyFor(_ title: String) -> String { "Ответ по теме.\n[[opened-title: " + title + "]]" }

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
        // Real opening language wins over UI/English instruction wording,
        // including short RU/UK slang and wrong-language native auto titles.
        precondition(ChatContextTitle.conversationLanguage(question: "Шо ты?", answer: "All fine") == "ru")
        precondition(ChatContextTitle.conversationLanguage(question: "Шо ти?", answer: "All fine") == "uk")
        precondition(ChatContextTitle.conversationLanguage(question: "What's up?", answer: "Всё хорошо") == "en")
        precondition(ChatContextTitle.make(question: "Шо ты?", answer: replyFor("Greeting"), completed: true) == "Приветствие")
        precondition(ChatContextTitle.make(question: "Як справи?", answer: replyFor("Greeting"), completed: true) == "Привітання")
        precondition(ChatContextTitle.make(question: "Hello", answer: replyFor("Приветствие"), completed: true) == "Greeting")
        precondition(ChatContextTitle.make(question: "Шо ты?", answer: "Всё отлично!", completed: true,
                                           nativeTitle: "Greeting") == "Приветствие")
        precondition(ChatContextTitle.make(question: "Шо ты?", answer: reply, completed: true,
                                           nativeTitle: "Greeting") == "Приветствие")
        precondition(ChatContextTitle.make(question: "Шо ты?", answer: reply, completed: true,
                                           nativeTitle: "Manually chosen English label", preserveNativeTitle: true) == "Manually chosen English label")
        precondition(ChatContextTitle.make(question: "Як справи?", answer: replyFor("Приветствие"), completed: true) == "Привітання")
        precondition(ChatContextTitle.make(question: "Расскажи как настроить сервер", answer: replyFor("Greeting"), completed: true) == nil)
        precondition(ChatContextTitle.make(question: "Як налаштувати сервер?", answer: replyFor("Налаштування сервера"), completed: true) == "Налаштування сервера")
        precondition(ChatContextTitle.make(question: "Пожалуйста, настрой сервер", answer: replyFor("Настройка сервера"), completed: true) == "Настройка сервера")
        precondition(ChatContextTitle.make(question: "Please configure the server", answer: replyFor("Server configuration"), completed: true) == "Server configuration")
        precondition(ChatContextTitle.marker(in: replyFor("Short contextual title")) == nil)
        precondition(ChatContextTitle.marker(in: replyFor("<localized title>")) == nil)
        precondition(ChatContextTitle.marker(in: replyFor("Новый чат")) == nil)
        precondition(ChatContextTitle.marker(in: "Ответ [[opened-title: Настройка сервера]]") == nil)
        // Exact localized transport captions cannot set the language;
        // the spoken transcript and genuine answer supply it.
        precondition(ChatContextTitle.conversationLanguage(question: "Голосовое сообщение\nРасшифровка: Hello", answer: "Привіт") == "en")
        precondition(ChatContextTitle.conversationLanguage(question: "Фото", answer: "Привіт, як ти?") == "uk")
        precondition(ChatContextTitle.conversationLanguage(question: "User attached a file in the project: /tmp/file\n```js\nconst hello = 1;\n```", answer: "Це вже зроблено") == "uk")
        // Retried marker remains bound to the opening exchange even if a
        // later reply is in a different language.
        precondition(ChatContextTitle.make(question: "Шо ты?", answer: replyFor("Greeting"), completed: true,
                                           openingAnswer: "Всё хорошо!") == "Приветствие")
        print("Chat contextual-title checks passed.")
    }
}

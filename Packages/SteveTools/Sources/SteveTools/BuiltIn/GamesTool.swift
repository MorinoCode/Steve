import Foundation
import SteveCore

/// An in-progress word guess game.
public struct WordGuessState: Codable, Hashable, Sendable {
    public var word: String
    public var guessedLetters: [String]
    public var wrongGuesses: Int
    public var maxWrong: Int
    public var startedAt: Date

    public init(
        word: String,
        guessedLetters: [String] = [],
        wrongGuesses: Int = 0,
        maxWrong: Int = 6,
        startedAt: Date = Date()
    ) {
        self.word = word.lowercased()
        self.guessedLetters = guessedLetters
        self.wrongGuesses = wrongGuesses
        self.maxWrong = max(1, maxWrong)
        self.startedAt = startedAt
    }

    public var remainingAttempts: Int {
        max(0, maxWrong - wrongGuesses)
    }

    public var maskedWord: String {
        let guessed = Set(guessedLetters.map { $0.lowercased() })
        let characters = word.map { character -> String in
            if character == " " { return " " }
            return guessed.contains(String(character)) ? String(character) : "_"
        }
        return characters.joined(separator: " ")
    }

    public var wrongLetters: [String] {
        guessedLetters.filter { letter in
            guard letter.count == 1 else { return false }
            return !word.contains(letter.lowercased())
        }
    }

    public var isSolved: Bool {
        let guessed = Set(guessedLetters.map { $0.lowercased() })
        return word.allSatisfy { character in
            character == " " || guessed.contains(String(character))
        }
    }
}

/// One multiple-choice trivia question.
public struct TriviaQuestion: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let question: String
    public let choices: [String]
    public let answerIndex: Int

    public init(id: String, question: String, choices: [String], answerIndex: Int) {
        self.id = id
        self.question = question
        self.choices = choices
        self.answerIndex = answerIndex
    }

    public var answer: String {
        guard choices.indices.contains(answerIndex) else { return "" }
        return choices[answerIndex]
    }
}

/// State for a 20 Questions game. Steve thinks of a secret; the user asks
/// yes/no questions or guesses the answer.
public struct TwentyQuestionsState: Codable, Hashable, Sendable {
    public let secret: String
    public var category: String
    public var questionsAsked: Int
    public var maxQuestions: Int
    public var previousQuestions: [String]
    public var previousAnswers: [String]

    public init(
        secret: String,
        category: String,
        questionsAsked: Int = 0,
        maxQuestions: Int = 20,
        previousQuestions: [String] = [],
        previousAnswers: [String] = []
    ) {
        self.secret = secret
        self.category = category
        self.questionsAsked = questionsAsked
        self.maxQuestions = maxQuestions
        self.previousQuestions = previousQuestions
        self.previousAnswers = previousAnswers
    }

    public var remaining: Int {
        max(0, maxQuestions - questionsAsked)
    }

    public var isOver: Bool {
        questionsAsked >= maxQuestions
    }
}

/// State for a Hangman game.
public struct HangmanState: Codable, Hashable, Sendable {
    public var word: String
    public var guessedLetters: [String]
    public var wrongGuesses: Int
    public var maxWrong: Int
    public var startedAt: Date

    public init(
        word: String,
        guessedLetters: [String] = [],
        wrongGuesses: Int = 0,
        maxWrong: Int = 6,
        startedAt: Date = Date()
    ) {
        self.word = word.lowercased()
        self.guessedLetters = guessedLetters
        self.wrongGuesses = wrongGuesses
        self.maxWrong = max(1, maxWrong)
        self.startedAt = startedAt
    }

    public var remainingAttempts: Int {
        max(0, maxWrong - wrongGuesses)
    }

    public var maskedWord: String {
        let guessed = Set(guessedLetters.map { $0.lowercased() })
        let characters = word.map { character -> String in
            if character == " " { return " " }
            return guessed.contains(String(character)) ? String(character) : "_"
        }
        return characters.joined(separator: " ")
    }

    public var wrongLetters: [String] {
        guessedLetters.filter { letter in
            guard letter.count == 1 else { return false }
            return !word.contains(letter.lowercased())
        }
    }

    public var isSolved: Bool {
        let guessed = Set(guessedLetters.map { $0.lowercased() })
        return word.allSatisfy { character in
            character == " " || guessed.contains(String(character))
        }
    }
}

/// Saved scores and active game state.
public struct GamesProgress: Codable, Hashable, Sendable {
    public var score: Int
    public var wins: Int
    public var losses: Int
    public var draws: Int
    public var totalGames: Int
    public var wordWins: Int
    public var wordLosses: Int
    public var triviaAsked: Int
    public var triviaCorrect: Int
    public var activeWord: WordGuessState?
    public var currentTriviaID: String?
    public var askedTriviaIDs: [String]
    public var activeTwentyQuestions: TwentyQuestionsState?
    public var activeHangman: HangmanState?

    public init(
        score: Int = 0,
        wins: Int = 0,
        losses: Int = 0,
        draws: Int = 0,
        totalGames: Int = 0,
        wordWins: Int = 0,
        wordLosses: Int = 0,
        triviaAsked: Int = 0,
        triviaCorrect: Int = 0,
        activeWord: WordGuessState? = nil,
        currentTriviaID: String? = nil,
        askedTriviaIDs: [String] = [],
        activeTwentyQuestions: TwentyQuestionsState? = nil,
        activeHangman: HangmanState? = nil
    ) {
        self.score = score
        self.wins = wins
        self.losses = losses
        self.draws = draws
        self.totalGames = totalGames
        self.wordWins = wordWins
        self.wordLosses = wordLosses
        self.triviaAsked = triviaAsked
        self.triviaCorrect = triviaCorrect
        self.activeWord = activeWord
        self.currentTriviaID = currentTriviaID
        self.askedTriviaIDs = askedTriviaIDs
        self.activeTwentyQuestions = activeTwentyQuestions
        self.activeHangman = activeHangman
    }
}

/// Thread-safe local game state store. Supports in-memory use in tests.
public final class GamesStore: @unchecked Sendable {
    public static let shared = GamesStore()

    private let lock = NSLock()
    private let defaults: UserDefaults?
    private let storageKey: String
    private var memoryProgress = GamesProgress()

    public init(
        suiteName: String? = nil,
        inMemory: Bool = false,
        storageKey: String = "steve.games.progress.v1"
    ) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
        self.storageKey = storageKey
    }

    public func load() -> GamesProgress {
        lock.lock()
        defer { lock.unlock() }
        return readLocked()
    }

    @discardableResult
    public func update(_ change: (inout GamesProgress) -> Void) -> GamesProgress {
        lock.lock()
        var progress = readLocked()
        change(&progress)
        writeLocked(progress)
        lock.unlock()
        return progress
    }

    public func reset() {
        lock.lock()
        if let defaults {
            defaults.removeObject(forKey: storageKey)
        } else {
            memoryProgress = GamesProgress()
        }
        lock.unlock()
    }

    private func readLocked() -> GamesProgress {
        if let defaults {
            guard let data = defaults.data(forKey: storageKey),
                  let decoded = try? JSONDecoder().decode(GamesProgress.self, from: data) else {
                return GamesProgress()
            }
            return decoded
        }
        return memoryProgress
    }

    private func writeLocked(_ progress: GamesProgress) {
        if let defaults {
            if let data = try? JSONEncoder().encode(progress) {
                defaults.set(data, forKey: storageKey)
            }
        } else {
            memoryProgress = progress
        }
    }
}

/// Small deterministic game collection: rock-paper-scissors, word guess, and
/// multiple-choice trivia. Results and scores are stored locally.
public struct GamesTool: SteveTool {
    public let id = "games"
    public let name = "games"
    public let description = "Play short games with the user. Actions: rock_paper_scissors (choice: rock, paper, or scissors), word_guess (start a word game with no guess, guess a letter or word with guess; aliases word_guess_start, word_guess_guess, word_guess_status), trivia (shows the current question or starts one; add answer to check it; add next true or use trivia_next for another question; trivia_list lists categories), twenty_questions_start (Steve picks a secret; ask yes/no questions), twenty_questions_guess (ask a yes/no question or guess the secret), twenty_questions_status (show current state), hangman_start (start hangman), hangman_guess (guess a letter), hangman_status (show current state), score or status. Use when the user wants to play a game, asks for trivia, rock-paper-scissors, a word game, 20 questions, hangman, or their game score."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Game action to perform.",
                    enumValues: [
                        "rock_paper_scissors", "word_guess", "word_guess_start",
                        "word_guess_guess", "word_guess_status", "trivia",
                        "trivia_answer", "trivia_next", "trivia_list", "score", "status",
                        "twenty_questions_start", "twenty_questions_guess",
                        "twenty_questions_status", "hangman_start", "hangman_guess",
                        "hangman_status",
                    ]
                ),
                "choice": .string(
                    "For rock_paper_scissors.",
                    enumValues: ["rock", "paper", "scissors"]
                ),
                "guess": .string("For word_guess, hangman_guess: one letter or the whole word. For twenty_questions_guess: a yes/no question or the full answer."),
                "answer": .string("For trivia: the answer choice number, letter, or text."),
                "next": .boolean("For trivia: true to move to another question."),
                "id": .string("Optional question id for trivia."),
            ],
            required: ["action"]
        )
    }

    private static let rpsChoices = ["rock", "paper", "scissors"]
    private static let wordBank = [
        "apple", "banana", "coffee", "garden", "planet",
        "silver", "window", "bridge", "orange", "rocket",
        "summer", "winter", "pencil", "pocket", "monkey",
    ]

    private static let triviaBank: [TriviaQuestion] = [
        TriviaQuestion(
            id: "red-planet",
            question: "Which planet is known as the Red Planet?",
            choices: ["Mars", "Venus", "Jupiter", "Mercury"],
            answerIndex: 0
        ),
        TriviaQuestion(
            id: "continents",
            question: "How many continents are there on Earth?",
            choices: ["Five", "Six", "Seven", "Eight"],
            answerIndex: 2
        ),
        TriviaQuestion(
            id: "tokyo",
            question: "What is the capital of Japan?",
            choices: ["Osaka", "Kyoto", "Tokyo", "Seoul"],
            answerIndex: 2
        ),
        TriviaQuestion(
            id: "mandarin",
            question: "Which language has the most native speakers?",
            choices: ["English", "Mandarin Chinese", "Spanish", "Hindi"],
            answerIndex: 1
        ),
        TriviaQuestion(
            id: "co2",
            question: "Which gas do plants absorb from the air for photosynthesis?",
            choices: ["Oxygen", "Nitrogen", "Carbon dioxide", "Hydrogen"],
            answerIndex: 2
        ),
        TriviaQuestion(
            id: "mona-lisa",
            question: "Who painted the Mona Lisa?",
            choices: ["Vincent van Gogh", "Pablo Picasso", "Leonardo da Vinci", "Claude Monet"],
            answerIndex: 2
        ),
        TriviaQuestion(
            id: "pacific",
            question: "Which is the largest ocean on Earth?",
            choices: ["Atlantic", "Indian", "Arctic", "Pacific"],
            answerIndex: 3
        ),
        TriviaQuestion(
            id: "two-hours",
            question: "How many minutes are there in two hours?",
            choices: ["60", "90", "120", "150"],
            answerIndex: 2
        ),
        TriviaQuestion(
            id: "primary-color",
            question: "Which of these is a primary color?",
            choices: ["Green", "Orange", "Purple", "Blue"],
            answerIndex: 3
        ),
        TriviaQuestion(
            id: "sqrt-81",
            question: "What is the square root of 81?",
            choices: ["7", "8", "9", "10"],
            answerIndex: 2
        ),
    ]

    private static let twentyQuestionsBank: [String: String] = [
        "elephant": "animal",
        "pizza": "food",
        "eiffel tower": "place",
        "guitar": "object",
        "sun": "nature",
        "doctor": "person",
        "diamond": "object",
        "rainbow": "nature",
        "library": "place",
        "chocolate": "food",
    ]

    private static let hangmanBank: [String] = [
        "planet", "garden", "rocket", "bridge", "window",
        "silver", "summer", "winter", "pencil", "monkey",
        "coffee", "orange", "pocket", "planet", "bridge",
    ]

    private let store: GamesStore
    private let randomIndex: @Sendable (Int) -> Int
    private let now: @Sendable () -> Date

    public init(
        store: GamesStore = .shared,
        randomIndex: @escaping @Sendable (Int) -> Int = { upperBound in
            upperBound > 0 ? Int.random(in: 0..<upperBound) : 0
        },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.randomIndex = randomIndex
        self.now = now
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "rock_paper_scissors":
            return rockPaperScissors(arguments)
        case "word_guess":
            if arguments.optionalString("guess") != nil {
                return wordGuess(arguments)
            }
            if store.load().activeWord != nil {
                return wordStatus()
            }
            return startWordGuess()
        case "word_guess_start":
            return startWordGuess()
        case "word_guess_guess":
            return wordGuess(arguments)
        case "word_guess_status":
            return wordStatus()
        case "trivia":
            if arguments.optionalString("answer") != nil || arguments["answer"]?.intValue != nil {
                return answerTrivia(arguments)
            }
            if arguments.optionalBool("next") == true {
                return nextTrivia()
            }
            return currentOrNextTrivia()
        case "trivia_answer":
            return answerTrivia(arguments)
        case "trivia_next":
            return nextTrivia()
        case "trivia_list":
            return listTrivia()
        case "twenty_questions_start":
            return startTwentyQuestions()
        case "twenty_questions_guess":
            return twentyQuestionsGuess(arguments)
        case "twenty_questions_status":
            return twentyQuestionsStatus()
        case "hangman_start":
            return startHangman()
        case "hangman_guess":
            return hangmanGuess(arguments)
        case "hangman_status":
            return hangmanStatus()
        case "score", "status":
            return scoreStatus()
        default:
            return .failure("Unknown games action '\(action)'. Use rock_paper_scissors, word_guess, word_guess_start, word_guess_guess, word_guess_status, trivia, trivia_answer, trivia_next, trivia_list, twenty_questions_start, twenty_questions_guess, twenty_questions_status, hangman_start, hangman_guess, hangman_status, score, or status.")
        }
    }

    // MARK: - Rock, paper, scissors

    private func rockPaperScissors(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let raw = arguments.optionalString("choice") ?? arguments.optionalString("move") else {
            return .failure("Choose rock, paper, or scissors.")
        }
        let choice = Self.normalizeRPS(raw)
        guard Self.rpsChoices.contains(choice) else {
            return .failure("Unknown choice '\(raw)'. Choose rock, paper, or scissors.")
        }
        let opponent = Self.rpsChoices[normalizedIndex(3)]
        let outcome: String
        if choice == opponent {
            outcome = "draw"
        } else if (choice == "rock" && opponent == "scissors")
                    || (choice == "paper" && opponent == "rock")
                    || (choice == "scissors" && opponent == "paper") {
            outcome = "win"
        } else {
            outcome = "loss"
        }

        let progress = store.update { progress in
            progress.totalGames += 1
            switch outcome {
            case "win":
                progress.score += 1
                progress.wins += 1
            case "loss":
                progress.losses += 1
            default:
                progress.draws += 1
            }
        }

        let ending: String
        switch outcome {
        case "win": ending = "You win!"
        case "loss": ending = "I win this round."
        default: ending = "It's a draw."
        }
        return .success(
            "You chose \(choice). I chose \(opponent). \(ending) Score: \(progress.score).",
            metadata: [
                "your_choice": choice,
                "my_choice": opponent,
                "outcome": outcome,
                "score": String(progress.score),
                "wins": String(progress.wins),
                "losses": String(progress.losses),
                "draws": String(progress.draws),
            ]
        )
    }

    private static func normalizeRPS(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch value {
        case "r", "rock": return "rock"
        case "p", "paper": return "paper"
        case "s", "scissors", "scissor": return "scissors"
        default: return value
        }
    }

    // MARK: - Word guess

    private func startWordGuess() -> ToolOutput {
        let word = Self.wordBank[normalizedIndex(Self.wordBank.count)]
        let state = WordGuessState(word: word, startedAt: now())
        store.update { progress in
            progress.activeWord = state
        }
        return .success(
            "Word guess started: \(state.maskedWord) (\(word.count) letters, \(state.maxWrong) wrong guesses allowed). Guess a letter or the whole word.",
            metadata: [
                "state": "in_progress",
                "masked": state.maskedWord,
                "letters": String(word.count),
                "attemptsLeft": String(state.remainingAttempts),
                "maxWrong": String(state.maxWrong),
            ]
        )
    }

    private func wordGuess(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let rawGuess = arguments.optionalString("guess") ?? arguments.optionalString("text") else {
            return .failure("Guess a letter or the whole word.")
        }
        guard let active = store.load().activeWord else {
            return .failure("No word game is in progress. Start one with action word_guess_start or word_guess without a guess.")
        }
        let guess = rawGuess.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !guess.isEmpty else {
            return .failure("Guess a letter or the whole word.")
        }
        let isLetter = guess.count == 1 && guess.allSatisfy(\.isLetter)
        guard isLetter || guess.allSatisfy({ $0.isLetter || $0 == " " || $0 == "-" }) else {
            return .failure("Use letters only for word guess.")
        }

        if isLetter {
            if active.guessedLetters.contains(guess) {
                return .success(
                    "You already guessed '\(guess)'. \(active.maskedWord). \(active.remainingAttempts) attempts left.",
                    metadata: [
                        "state": "in_progress",
                        "masked": active.maskedWord,
                        "attemptsLeft": String(active.remainingAttempts),
                        "duplicate": "true",
                    ]
                )
            }
            var updated = active
            updated.guessedLetters.append(guess)
            if !updated.word.contains(guess) {
                updated.wrongGuesses += 1
            }
            return resolveWord(updated, guessDescription: "letter '\(guess)'")
        }

        if guess == active.word {
            var updated = active
            for character in Set(active.word) where character != " " {
                let letter = String(character)
                if !updated.guessedLetters.contains(letter) {
                    updated.guessedLetters.append(letter)
                }
            }
            return resolveWord(updated, guessDescription: "the word")
        }

        // A wrong whole-word guess uses one attempt.
        var updated = active
        updated.wrongGuesses += 1
        return resolveWord(updated, guessDescription: "the word '\(guess)'")
    }

    private func resolveWord(_ state: WordGuessState, guessDescription: String) -> ToolOutput {
        if state.isSolved {
            let progress = store.update { progress in
                progress.activeWord = nil
                progress.score += 1
                progress.wins += 1
                progress.totalGames += 1
                progress.wordWins += 1
            }
            return .success(
                "Correct! You guessed \(guessDescription). The word was \(state.word). You win! Score: \(progress.score).",
                metadata: [
                    "state": "won",
                    "word": state.word,
                    "outcome": "win",
                    "score": String(progress.score),
                    "attemptsLeft": String(state.remainingAttempts),
                ]
            )
        }
        if state.remainingAttempts <= 0 {
            let progress = store.update { progress in
                progress.activeWord = nil
                progress.losses += 1
                progress.totalGames += 1
                progress.wordLosses += 1
            }
            return .success(
                "Out of guesses. The word was \(state.word). Better luck next round!",
                metadata: [
                    "state": "lost",
                    "word": state.word,
                    "outcome": "loss",
                    "score": String(progress.score),
                    "attemptsLeft": "0",
                ]
            )
        }
        store.update { progress in
            progress.activeWord = state
        }
        return .success(
            "\(state.maskedWord). Wrong letters: \(state.wrongLetters.joined(separator: ", ")). \(state.remainingAttempts) attempts left.",
            metadata: [
                "state": "in_progress",
                "masked": state.maskedWord,
                "word": state.word,
                "attemptsLeft": String(state.remainingAttempts),
                "wrongLetters": state.wrongLetters.joined(separator: ","),
            ]
        )
    }

    private func wordStatus() -> ToolOutput {
        guard let active = store.load().activeWord else {
            return .success(
                "No word game is in progress. Say “start a word game” to play.",
                metadata: ["state": "idle", "attemptsLeft": "0"]
            )
        }
        return .success(
            "Current word: \(active.maskedWord). Wrong letters: \(active.wrongLetters.joined(separator: ", ")). \(active.remainingAttempts) attempts left.",
            metadata: [
                "state": "in_progress",
                "masked": active.maskedWord,
                "letters": String(active.word.count),
                "attemptsLeft": String(active.remainingAttempts),
            ]
        )
    }

    // MARK: - Trivia

    private func currentOrNextTrivia() -> ToolOutput {
        let progress = store.load()
        if let currentID = progress.currentTriviaID,
           let question = Self.triviaBank.first(where: { $0.id == currentID }) {
            return questionOutput(question, prefix: "Trivia question:")
        }
        return nextTrivia()
    }

    private func nextTrivia() -> ToolOutput {
        let progress = store.load()
        let currentBankCount = Self.triviaBank.count
        guard currentBankCount > 0 else {
            return .failure("No trivia questions are available right now.")
        }
        let start = normalizedIndex(currentBankCount)
        let asked = Set(progress.askedTriviaIDs)
        var selected: TriviaQuestion?
        for offset in 0..<currentBankCount {
            let candidate = Self.triviaBank[(start + offset) % currentBankCount]
            if !asked.contains(candidate.id) {
                selected = candidate
                break
            }
        }
        if selected == nil {
            selected = Self.triviaBank[start]
        }
        guard let question = selected else {
            return .failure("No trivia questions are available right now.")
        }
        store.update { progress in
            progress.currentTriviaID = question.id
            if !progress.askedTriviaIDs.contains(question.id) {
                progress.askedTriviaIDs.append(question.id)
                progress.triviaAsked += 1
            }
            // Keep the history bounded to one full pass through the bank.
            if progress.askedTriviaIDs.count > currentBankCount {
                progress.askedTriviaIDs = Array(progress.askedTriviaIDs.suffix(currentBankCount))
            }
        }
        return questionOutput(question, prefix: "Trivia question:")
    }

    private func questionOutput(_ question: TriviaQuestion, prefix: String) -> ToolOutput {
        let choices = question.choices.enumerated()
            .map { index, choice in "\(index + 1). \(choice)" }
            .joined(separator: "\n")
        return .success(
            "\(prefix) \(question.question)\n\(choices)\nReply with the number, letter, or answer. Say “next” for another question.",
            metadata: [
                "question_id": question.id,
                "question": question.question,
                "choices": question.choices.joined(separator: " | "),
                "choices_count": String(question.choices.count),
            ]
        )
    }

    private func listTrivia() -> ToolOutput {
        let count = Self.triviaBank.count
        return .success(
            "Trivia has \(count) general knowledge questions about space, geography, science, art, and numbers. Say “play trivia” to start a question.",
            metadata: ["count": String(count), "category": "general knowledge"]
        )
    }

    private func answerTrivia(_ arguments: [String: SendableValue]) -> ToolOutput {
        let rawAnswer: String?
        if let string = arguments.optionalString("answer") ?? arguments.optionalString("text") ?? arguments.optionalString("guess") {
            rawAnswer = string
        } else if let number = arguments["answer"]?.intValue {
            rawAnswer = String(number)
        } else {
            rawAnswer = nil
        }
        guard let rawAnswer else {
            return .failure("Give a trivia answer, for example the choice number or the answer text.")
        }
        let progress = store.load()
        guard let currentID = progress.currentTriviaID,
              let question = Self.triviaBank.first(where: { $0.id == currentID }) else {
            return .failure("There is no active trivia question. Start one with action trivia.")
        }
        let normalized = rawAnswer.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let answer = question.answer
        let answerLower = answer.lowercased()
        var isCorrect = normalized == answerLower
        if !isCorrect, let number = Int(normalized) {
            isCorrect = number - 1 == question.answerIndex
        }
        if !isCorrect, normalized.count == 1, let scalar = normalized.unicodeScalars.first {
            let letterIndex = Int(scalar.value) - Int(Character("a").unicodeScalars.first?.value ?? 97)
            isCorrect = letterIndex == question.answerIndex
        }
        if !isCorrect {
            let compact = normalized.replacingOccurrences(of: #"[^a-z0-9]"#, with: "", options: .regularExpression)
            let answerCompact = answerLower.replacingOccurrences(of: #"[^a-z0-9]"#, with: "", options: .regularExpression)
            isCorrect = !compact.isEmpty && compact == answerCompact
        }

        let updated = store.update { progress in
            progress.currentTriviaID = nil
            if isCorrect {
                progress.score += 1
                progress.triviaCorrect += 1
            }
        }
        if isCorrect {
            return .success(
                "Correct! The answer is \(answer). Score: \(updated.score). Say “next” for another question.",
                metadata: [
                    "correct": "true",
                    "answer": answer,
                    "question_id": question.id,
                    "score": String(updated.score),
                    "triviaAsked": String(updated.triviaAsked),
                    "triviaCorrect": String(updated.triviaCorrect),
                ]
            )
        }
        return .success(
            "Not quite. The answer is \(answer). Score: \(updated.score). Say “next” for another question.",
            metadata: [
                "correct": "false",
                "answer": answer,
                "question_id": question.id,
                "score": String(updated.score),
                "triviaAsked": String(updated.triviaAsked),
                "triviaCorrect": String(updated.triviaCorrect),
            ]
        )
    }

    // MARK: - Score and helpers

    private func scoreStatus() -> ToolOutput {
        let progress = store.load()
        var lines = [
            "Game score: \(progress.score)",
            "Wins: \(progress.wins), losses: \(progress.losses), draws: \(progress.draws), rounds: \(progress.totalGames).",
            "Word guess: \(progress.wordWins) wins, \(progress.wordLosses) losses.",
            "Trivia: \(progress.triviaCorrect) correct out of \(progress.triviaAsked).",
        ]
        if let active = progress.activeWord {
            lines.append("Active word guess: \(active.maskedWord) with \(active.remainingAttempts) attempts left.")
        }
        return .success(
            lines.joined(separator: "\n"),
            metadata: [
                "score": String(progress.score),
                "wins": String(progress.wins),
                "losses": String(progress.losses),
                "draws": String(progress.draws),
                "totalGames": String(progress.totalGames),
                "wordWins": String(progress.wordWins),
                "wordLosses": String(progress.wordLosses),
                "triviaAsked": String(progress.triviaAsked),
                "triviaCorrect": String(progress.triviaCorrect),
            ]
        )
    }

    // MARK: - 20 Questions

    private func startTwentyQuestions() -> ToolOutput {
        let keys = Array(Self.twentyQuestionsBank.keys)
        let secret = keys[normalizedIndex(keys.count)]
        let category = Self.twentyQuestionsBank[secret] ?? "object"
        let state = TwentyQuestionsState(secret: secret, category: category)
        store.update { progress in
            progress.activeTwentyQuestions = state
        }
        return .success(
            "20 Questions started! I’m thinking of a \(category). Ask me yes/no questions to figure it out. You have \(state.maxQuestions) questions. \(state.remaining) left.",
            metadata: [
                "state": "in_progress",
                "category": category,
                "questionsLeft": String(state.remaining),
                "maxQuestions": String(state.maxQuestions),
            ]
        )
    }

    private func twentyQuestionsGuess(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let raw = arguments.optionalString("guess") ?? arguments.optionalString("text") else {
            return .failure("Ask a yes/no question or guess the answer.")
        }
        guard let progress = store.load().activeTwentyQuestions else {
            return .failure("No 20 Questions game in progress. Start one with twenty_questions_start.")
        }
        guard !progress.isOver else {
            return .failure("The game is over. The secret was \(progress.secret). Start a new game with twenty_questions_start.")
        }

        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let yesWords = ["yes", "yeah", "yep", "y", "true"]
        let noWords = ["no", "nope", "n", "false"]
        let isYes = yesWords.contains(input)
        let isNo = noWords.contains(input)

        let answer: String
        let secretLower = progress.secret.lowercased()

        // If the user is guessing the whole answer
        if input == secretLower {
            let updated = store.update { p in
                p.activeTwentyQuestions = nil
                p.score += 1
                p.wins += 1
                p.totalGames += 1
            }
            return .success(
                "Correct! The secret was \(progress.secret). You win! Score: \(updated.score).",
                metadata: ["state": "won", "secret": progress.secret, "score": String(updated.score)]
            )
        }

        // Simple heuristic: check for common attribute words
        if input.contains("is it") || input.contains("does it") || input.contains("can it") {
            let yesIndicators = ["big", "small", "round", "red", "blue", "green", "hot", "cold",
                                 "sweet", "sour", "loud", "quiet", "fast", "slow", "old", "new",
                                 "heavy", "light", "hard", "soft", "wet", "dry", "dark", "bright"]
            let noIndicators = ["alive", "human", "animal", "plant", "metal", "wood", "plastic"]
            if yesIndicators.contains(where: { input.contains($0) }) {
                answer = "Yes"
            } else if noIndicators.contains(where: { input.contains($0) }) {
                answer = "No"
            } else {
                answer = "I’m not sure — try a different question."
            }
        } else if input.contains("is") {
            answer = "Maybe — try asking more specifically."
        } else {
            answer = "I’m not sure — try asking a yes/no question, or guess the answer!"
        }

        let updatedState = TwentyQuestionsState(
            secret: progress.secret,
            category: progress.category,
            questionsAsked: progress.questionsAsked + 1,
            maxQuestions: progress.maxQuestions,
            previousQuestions: progress.previousQuestions + [input],
            previousAnswers: progress.previousAnswers + [answer]
        )
        store.update { progress in
            progress.activeTwentyQuestions = updatedState
        }

        let remaining = updatedState.remaining
        if remaining == 0 {
            return .success(
                "\(answer) You’re out of questions! The secret was \(progress.secret). Better luck next time!",
                metadata: ["state": "lost", "secret": progress.secret, "answer": answer]
            )
        }
        return .success(
            "\(answer) (\(remaining) question\(remaining == 1 ? "" : "s") left).",
            metadata: ["state": "in_progress", "answer": answer, "questionsLeft": String(remaining)]
        )
    }

    private func twentyQuestionsStatus() -> ToolOutput {
        guard let progress = store.load().activeTwentyQuestions else {
            return .success(
                "No 20 Questions game in progress. Say “start twenty questions” to play.",
                metadata: ["state": "idle"]
            )
        }
        return .success(
            "20 Questions: I’m thinking of a \(progress.category). \(progress.questionsAsked)/\(progress.maxQuestions) questions asked, \(progress.remaining) left.",
            metadata: [
                "state": "in_progress",
                "category": progress.category,
                "questionsAsked": String(progress.questionsAsked),
                "questionsLeft": String(progress.remaining),
            ]
        )
    }

    // MARK: - Hangman

    private func startHangman() -> ToolOutput {
        let word = Self.hangmanBank[normalizedIndex(Self.hangmanBank.count)]
        let state = HangmanState(word: word, startedAt: now())
        store.update { progress in
            progress.activeHangman = state
        }
        return .success(
            "Hangman started: \(state.maskedWord) (\(word.count) letters, \(state.maxWrong) wrong guesses allowed). Guess a letter.",
            metadata: [
                "state": "in_progress",
                "masked": state.maskedWord,
                "letters": String(word.count),
                "attemptsLeft": String(state.remainingAttempts),
                "maxWrong": String(state.maxWrong),
            ]
        )
    }

    private func hangmanGuess(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let rawGuess = arguments.optionalString("guess") else {
            return .failure("Guess a letter.")
        }
        guard let active = store.load().activeHangman else {
            return .failure("No hangman game is in progress. Start one with hangman_start.")
        }
        let guess = rawGuess.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !guess.isEmpty, guess.count == 1, guess.allSatisfy(\.isLetter) else {
            return .failure("Guess a single letter.")
        }

        var updated = active
        if updated.guessedLetters.contains(guess) {
            return .success(
                "You already guessed '\(guess)'. \(updated.maskedWord). \(updated.remainingAttempts) attempts left.",
                metadata: ["state": "in_progress", "masked": updated.maskedWord, "duplicate": "true"]
            )
        }
        updated.guessedLetters.append(guess)
        if !updated.word.contains(guess) {
            updated.wrongGuesses += 1
        }

        if updated.isSolved {
            let p = store.update { progress in
                progress.activeHangman = nil
                progress.score += 1
                progress.wins += 1
                progress.totalGames += 1
            }
            return .success(
                "Correct! The word was \(updated.word). You win! Score: \(p.score).",
                metadata: ["state": "won", "word": updated.word, "score": String(p.score)]
            )
        }
        if updated.remainingAttempts <= 0 {
            let p = store.update { progress in
                progress.activeHangman = nil
                progress.losses += 1
                progress.totalGames += 1
            }
            return .success(
                "Out of guesses. The word was \(updated.word). Better luck next time!",
                metadata: ["state": "lost", "word": updated.word, "score": String(p.score)]
            )
        }
        store.update { progress in
            progress.activeHangman = updated
        }
        return .success(
            "\(updated.maskedWord). Wrong letters: \(updated.wrongLetters.joined(separator: ", ")). \(updated.remainingAttempts) attempts left.",
            metadata: [
                "state": "in_progress",
                "masked": updated.maskedWord,
                "attemptsLeft": String(updated.remainingAttempts),
                "wrongLetters": updated.wrongLetters.joined(separator: ","),
            ]
        )
    }

    private func hangmanStatus() -> ToolOutput {
        guard let active = store.load().activeHangman else {
            return .success(
                "No hangman game in progress. Say “start hangman” to play.",
                metadata: ["state": "idle"]
            )
        }
        return .success(
            "Hangman: \(active.maskedWord). Wrong letters: \(active.wrongLetters.joined(separator: ", ")). \(active.remainingAttempts) attempts left.",
            metadata: [
                "state": "in_progress",
                "masked": active.maskedWord,
                "attemptsLeft": String(active.remainingAttempts),
            ]
        )
    }

    // MARK: - Score and helpers

    private func normalizedIndex(_ count: Int) -> Int {
        guard count > 0 else { return 0 }
        let raw = randomIndex(count)
        let remainder = raw % count
        return remainder >= 0 ? remainder : remainder + count
    }
}

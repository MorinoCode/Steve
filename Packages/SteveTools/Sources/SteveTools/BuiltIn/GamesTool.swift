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
        askedTriviaIDs: [String] = []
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
    public let description = "Play short games with the user. Actions: rock_paper_scissors (choice: rock, paper, or scissors), word_guess (start a word game with no guess, guess a letter or word with guess; aliases word_guess_start, word_guess_guess, word_guess_status), trivia (shows the current question or starts one; add answer to check it; add next true or use trivia_next for another question; trivia_list lists categories), score or status. Use when the user wants to play a game, asks for trivia, rock-paper-scissors, a word game, or their game score."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Game action to perform.",
                    enumValues: [
                        "rock_paper_scissors", "word_guess", "word_guess_start",
                        "word_guess_guess", "word_guess_status", "trivia",
                        "trivia_answer", "trivia_next", "trivia_list", "score", "status",
                    ]
                ),
                "choice": .string(
                    "For rock_paper_scissors.",
                    enumValues: ["rock", "paper", "scissors"]
                ),
                "guess": .string("For word_guess: one letter or the whole word."),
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
        case "score", "status":
            return scoreStatus()
        default:
            return .failure("Unknown games action '\(action)'. Use rock_paper_scissors, word_guess, word_guess_start, word_guess_guess, word_guess_status, trivia, trivia_answer, trivia_next, trivia_list, score, or status.")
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

    private func normalizedIndex(_ count: Int) -> Int {
        guard count > 0 else { return 0 }
        let raw = randomIndex(count)
        let remainder = raw % count
        return remainder >= 0 ? remainder : remainder + count
    }
}

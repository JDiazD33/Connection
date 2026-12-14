import Foundation
import Testing
@testable import Connection

struct ProfileMemoryTests {
    let sample = """
    # Perfil
    ## Contexto de la entrevista
    Beca en Hungría
    ## Datos básicos
    - Nombre: Ana
    - Edad: Por completar
    ## Estudios
    Estudio ingeniería industrial.
    ## Familia y amigos
    Mi hermana revisa mis presentaciones.
    ## Intereses y tiempo libre
    Juego al voleibol cada sábado.
    ## Trabajo en equipo
    Acordamos comparar los dos prototipos.
    ## Metas
    Quiero apoyar a bibliotecas locales.
    ## Respuestas preparadas
    ### Tell me about yourself.
    ES: Cuéntame sobre ti.
    EN: I'm Ana, an engineering student.
    ### Why did you choose Hungary?
    I want to join the research group in Budapest.
    ### How old are you?
    ES: ¿Cuántos años tienes?
    EN: Por completar
    """

    @Test func readsBilingualAndLegacyEntries() {
        let index = ProfileMemory(markdown: sample)
        #expect(index.answerCount == 2)
        #expect(index.facts == 7)
        let saved = index.match("So, could you tell us about yourself?")
        #expect(saved?.translation == "Cuéntame sobre ti.")
        #expect(saved?.answer == "I'm Ana, an engineering student.")
        #expect(index.match("Why did you choose Hungary")?.answer.contains("Budapest") == true)
        #expect(index.match("How old are you?") == nil)
        #expect(!index.context(for: "How old are you?").contains("Por completar"))
    }

    @Test func avoidsReusingScriptsForDifferentQuestions() {
        let index = ProfileMemory(markdown: sample)
        #expect(index.match("Why did you choose China?") == nil)
        #expect(index.match("Why did you not choose Hungary?") == nil)
        #expect(index.match("Why did you choose Hungary in 2012?") == nil)
        #expect(index.match("Tell me about yourself and your project.") == nil)
        let different = ProfileMemory(markdown: sample, notes: "Empleo en Chile")
        #expect(different.match("Tell me about yourself") == nil)
        #expect(different.context(for: "Why here?").contains("Empleo en Chile"))
        #expect(ProfileMemory(markdown: sample, notes: "Beca en Hungría").answerCount == 2)
    }

    @Test func matchingHobbiesPreservesExtraConstraints() {
        let memory = ProfileMemory(markdown: """
        ## Respuestas preparadas
        ### What do you like to do in your free time?
        ES: ¿Qué te gusta hacer en tu tiempo libre?
        EN: I play volleyball.
        """)
        #expect(memory.match("What are your hobbies?")?.answer == "I play volleyball.")
        #expect(memory.match("What are your hobbies in winter?") == nil)
        #expect(!memory.vocabulary.contains("EN"))
        #expect(!memory.vocabulary.contains("ES"))
    }

    @Test func conflictingAnswersAreNotShownAutomatically() {
        let index = ProfileMemory(markdown: sample + "\n### Tell us about yourself.\nEN: My name is Bob.")
        #expect(index.match("Tell me about yourself.") == nil)
    }

    @Test func relevantFactsAfterLongSectionsStayAvailable() {
        let padding = (0..<350).map { "Actividad \($0) " + String(repeating: "otras notas ", count: 11) }.joined(separator: "\n")
        let index = ProfileMemory(markdown: "## Notas\n" + padding + "\n" + sample)
        let selected = index.context(for: "How would you handle a team disagreement and apply what you learned back home?")
        #expect(selected.count <= ProfileMemory.contextLimit)
        #expect(selected.contains("Ana"))
        #expect(selected.contains("prototipos"))
        #expect(selected.contains("bibliotecas"))
        #expect(!selected.contains("Budapest"))
        #expect(index.context(for: "What are your hobbies?").contains("voleibol"))
        #expect(index.context(for: "Could you explain?", preceding: "Tell me about your sister.").contains("hermana"))
        #expect(index.match("Tell me about yourself?") != nil)
    }

    @Test func newPromptContainsInterviewAndRequiredFormat() {
        let prompt = ProfilePrompt.instructions(notes: "Entrevista de trabajo en China")
        #expect(prompt.contains("Entrevista de trabajo en China"))
        #expect(prompt.contains("### Tell me about yourself."))
        #expect(prompt.contains("ES:"))
        #expect(prompt.contains("EN:"))
    }

    @Test func englishCanBeReadBeforeTranslationArrives() {
        let early = ReplyParser.parse("EN: I built a prototype.\nE", isComplete: false)
        #expect(early.answer == "I built a prototype.")
        #expect(early.translation == "")
        let final = ReplyParser.parse("EN: I built a prototype.\nES: ¿Qué hiciste?", isComplete: true)
        #expect(final.answer == early.answer)
        #expect(final.translation == "¿Qué hiciste?")
    }

    @Test func fourSecondManualPreferenceStillProtectsUnclearEndings() {
        let start = ContinuousClock.now
        for (text, final, fast, wait) in [("How are you?", true, true, 750),
                                          ("How are you?", false, true, 5000),
                                          ("How are you?", true, false, 4000),
                                          ("What is your favorite movie?", true, true, 5500),
                                          ("Can you tell me about", true, true, 6000)] {
            var speech = QuestionAssembler(tolerance: .seconds(4), fast: fast)
            speech.heard(text, final: final, speaker: 0, preceding: "", at: start)
            speech.quiet(since: start)
            #expect(speech.deadline == start + .milliseconds(wait))
        }
    }

    @Test func fastSilenceDoesNotLoseMovieOrIncompleteQuestion() {
        let start = ContinuousClock.now
        for (text, wait) in [("How does your family support your studies?", 750),
                             ("What do you do in your free time?", 750),
                             ("What is your favorite movie?", 3500),
                             ("Could you tell me about...", 4000)] {
            var speech = QuestionAssembler(tolerance: .milliseconds(750))
            speech.heard(text, final: true, speaker: 0, preceding: "", at: start)
            speech.quiet(since: start)
            #expect(speech.deadline == start + .milliseconds(wait))
        }
    }
}

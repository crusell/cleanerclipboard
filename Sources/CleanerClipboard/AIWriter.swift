import ClipCore
import FoundationModels

/// Placeholder text written on the Mac by Apple Intelligence. Nothing leaves the Mac.
enum AIWriter {
    enum Failure: Error {
        case unavailable(String)
        case declined

        var message: String {
            switch self {
            case .unavailable(let why): why
            case .declined: "Apple Intelligence didn't write this one."
            }
        }
    }

    static func write(_ request: PlaceholderRequest, topic: String) async -> Result<PlaceholderText, Failure> {
        let model = SystemLanguageModel.default
        let instructions = "You write friendly placeholder text for designs and documents."
        let session = LanguageModelSession(model: model, instructions: instructions)
        switch model.availability {
        case .available: break
        case .unavailable(.deviceNotEligible): return .failure(.unavailable("This Mac can't use Apple Intelligence."))
        case .unavailable(.appleIntelligenceNotEnabled): return .failure(.unavailable("Apple Intelligence is off in System Settings."))
        case .unavailable(.modelNotReady):
            // Also said while the model is not loaded yet: ask for it, wait a little, then try anyway.
            session.prewarm()
            for _ in 0..<16 where model.availability != .available {
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled { return .failure(.declined) }
            }
        case .unavailable: return .failure(.unavailable("Apple Intelligence isn't available."))
        }
        let subject = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        let about = subject.isEmpty ? "a light, everyday subject of your choice" : subject
        var parts: [String] = []
        if request.headline { parts.append("a short headline in sentence case, without a full stop") }
        if request.paragraphs > 0 {
            parts.append(request.paragraphs == 1 ? "one paragraph of 3 to 5 sentences" : "\(request.paragraphs) paragraphs of 3 to 5 sentences each")
        }
        let prompt = """
            Write placeholder text about \(about): \(parts.joined(separator: ", then ")). \
            Use UK English. Put a blank line between the headline and each paragraph. \
            No markdown, no labels, no numbering and nothing else.
            """
        do {
            let answer = try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.9)).content
            let text = PlaceholderText(answer: answer, request: request)
            guard text.headline != nil || !request.headline, !text.paragraphs.isEmpty || request.paragraphs == 0 else { return .failure(.declined) }
            return .success(text)
        } catch LanguageModelSession.GenerationError.assetsUnavailable {
            return .failure(.unavailable("Apple Intelligence is still downloading or getting ready. Try again in a while."))
        } catch let error as LanguageModelSession.GenerationError {
            return .failure(.unavailable(error.errorDescription.map { "Apple Intelligence: \($0)" } ?? "Apple Intelligence didn't write this one."))
        } catch {
            return .failure(.declined)
        }
    }
}

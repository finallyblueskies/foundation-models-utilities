//===----------------------------------------------------------------------===//
//
// This source file is part of the Foundation Models open source project.
//
// Copyright © 2024-2027 Apple Inc. and the Foundation Models project authors.
//
// Licensed under the Apache License v2.0
//
// See LICENSE.txt for license information
//
//===----------------------------------------------------------------------===//
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import FoundationModels
@testable import FoundationModelsUtilities
import Testing

extension ResponsesTests {
  @Suite struct BackgroundResume {
    init() { ResponsesMockSSEProtocol.reset() }

    @Test func `omits background by default`() async throws {
      ResponsesMockSSEProtocol.handler = { _ in (200, ResponsesMockSSE.text("OK")) }

      let session = LanguageModelSession(model: makeResponsesMockModel())
      let _ = try await session.respond(to: "test")

      let body = try responsesRequestBody()
      #expect(body["background"] == nil)
    }

    @Test func `sends background flag when enabled`() async throws {
      ResponsesMockSSEProtocol.handler = { _ in (200, ResponsesMockSSE.text("OK")) }

      var model = makeResponsesMockModel()
      model.background = true
      let session = LanguageModelSession(model: model)
      let _ = try await session.respond(to: "test")

      let body = try responsesRequestBody()
      #expect(body["background"] as? Bool == true)
    }

    @Test func `tracks response id and sequence numbers mid-stream`() async throws {
      // No terminal event: the response ID must survive the stream ending
      // abruptly, since that is exactly the resumable case.
      ResponsesMockSSEProtocol.handler = { _ in
        (
          200,
          ResponsesMockSSE.events([
            (
              "response.created",
              ["sequence_number": 1, "response": ["id": "resp_42", "status": "in_progress", "usage": NSNull()]]
            ),
            ("response.output_text.delta", ["sequence_number": 2, "delta": "Hel", "item_id": "msg_1"]),
            ("response.output_text.delta", ["sequence_number": 3, "delta": "lo", "item_id": "msg_1"]),
          ])
        )
      }

      let state = ResponsesLanguageModel.StreamState()
      var model = makeResponsesMockModel()
      model.streamState = state
      let session = LanguageModelSession(model: model)
      let _ = try await session.respond(to: "test")

      #expect(state.responseID == "resp_42")
      #expect(state.sequenceNumber == 3)
    }

    @Test func `clears response id at terminal events`() async throws {
      ResponsesMockSSEProtocol.handler = { _ in (200, ResponsesMockSSE.text("Done")) }

      let state = ResponsesLanguageModel.StreamState()
      var model = makeResponsesMockModel()
      model.streamState = state
      let session = LanguageModelSession(model: model)
      let _ = try await session.respond(to: "test")

      #expect(state.responseID == nil)
    }

    @Test func `armed resume issues a GET and streams the reattached response`() async throws {
      ResponsesMockSSEProtocol.handler = { _ in (200, ResponsesMockSSE.text("Resumed reply")) }

      let state = ResponsesLanguageModel.StreamState()
      var model = makeResponsesMockModel()
      model.streamState = state
      state.armResume(responseID: "resp_9", startingAfter: 5)

      let session = LanguageModelSession(model: model)
      let _ = try await session.respond(to: "test")

      #expect(session.transcript.responseText == "Resumed reply")

      let request = try capturedResponsesRequest()
      #expect(request.httpMethod == "GET")
      #expect(request.url?.path.hasSuffix("/responses/resp_9") == true)
      let query = request.url?.query ?? ""
      #expect(query.contains("stream=true"))
      #expect(query.contains("starting_after=5"))
    }

    @Test func `resume token is consumed after one request`() async throws {
      ResponsesMockSSEProtocol.handler = { request in
        (200, ResponsesMockSSE.text(request.httpMethod == "GET" ? "Tail" : "Fresh"))
      }

      let state = ResponsesLanguageModel.StreamState()
      var model = makeResponsesMockModel()
      model.streamState = state
      state.armResume(responseID: "resp_9")

      let session = LanguageModelSession(model: model)
      let _ = try await session.respond(to: "first")
      let _ = try await session.respond(to: "second")

      let request = try capturedResponsesRequest()
      #expect(request.httpMethod == "POST")
    }
  }
}

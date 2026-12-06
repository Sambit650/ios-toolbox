//
//  HTTPTransport.swift
//  ToolboxNetworking
//

import Foundation

/// Abstraction over the thing that actually performs a request.
/// `URLSession` conforms out of the box; use ``MockTransport`` in tests.
public protocol HTTPTransport: Sendable {
  func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: HTTPTransport {
  public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    if #available(iOS 15.0, macOS 12.0, tvOS 15.0, watchOS 8.0, *) {
      return try await data(for: request, delegate: nil)
    }
    return try await legacyData(for: request)
  }

  /// iOS 14 fallback: bridges `dataTask` to async/await, cancelling the task with the caller.
  private func legacyData(for request: URLRequest) async throws -> (Data, URLResponse) {
    let box = TaskBox()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let task = dataTask(with: request) { data, response, error in
          if let error {
            continuation.resume(throwing: error)
          } else if let data, let response {
            continuation.resume(returning: (data, response))
          } else {
            continuation.resume(throwing: URLError(.badServerResponse))
          }
        }
        box.set(task)
        task.resume()
      }
    } onCancel: {
      box.cancel()
    }
  }
}

/// Holds the in-flight task so the cancellation handler can reach it from any thread.
private final class TaskBox: @unchecked Sendable {
  private let lock = NSLock()
  private var task: URLSessionTask?
  private var cancelled = false

  func set(_ task: URLSessionTask) {
    lock.lock()
    self.task = task
    let shouldCancel = cancelled
    lock.unlock()
    if shouldCancel { task.cancel() }
  }

  func cancel() {
    lock.lock()
    cancelled = true
    let task = self.task
    lock.unlock()
    task?.cancel()
  }
}

/// A transport that answers requests from a closure. Ideal for unit tests and SwiftUI previews.
public struct MockTransport: HTTPTransport {
  public typealias Handler = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
  private let handler: Handler

  public init(handler: @escaping Handler) {
    self.handler = handler
  }

  /// Always answers with the given status code and body.
  public static func stub(status: Int = 200, data: Data = Data(), headers: [String: String] = [:]) -> MockTransport {
    MockTransport { request in
      let response = HTTPURLResponse(
        url: request.url ?? URL(string: "https://mock.local")!,
        statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
      return (data, response)
    }
  }

  public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
    try await handler(request)
  }
}

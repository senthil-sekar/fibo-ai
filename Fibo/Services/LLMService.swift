//
//  LLMService.swift
//  Fibo
//
//  Resolves the on-device LLM provider.
//

import Foundation

enum LLMService {
    /// Returns the strictly local on-device LLM provider.
    static var activeProvider: any LLMProvider {
        LocalLLMProvider(modelPath: Configuration.LocalModel.path)
    }
}

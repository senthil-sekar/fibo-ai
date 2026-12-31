#!/bin/sh
# Compile and run the Foundation-only logic tests (ConversationRouter) with swiftc.
set -e
cd "$(dirname "$0")/.."
out="$(mktemp -d)/logic-tests"
swiftc -o "$out" Fibo/Services/ConversationRouter.swift Fibo/Assistant/AssistantRules.swift Fibo/Services/Sesame.swift Tests/LogicTests/SesameTests.swift Tests/LogicTests/main.swift
"$out"

//
//  ScoreKitExports.swift
//  SolaPraise
//
//  The chord reader lives in Packages/ScoreKit. It is imported here, once,
//  for the whole app: several of the app's files are also compiled by the
//  Tools/ checks with swiftc, beside the package's sources as one module,
//  where there is no ScoreKit module to import.
//

@_exported import ScoreKitCore
@_exported import ScoreKitReader

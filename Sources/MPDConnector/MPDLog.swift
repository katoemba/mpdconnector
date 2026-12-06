//
//  MPDLog.swift
//  MPDConnector
//
//  Shared loggers for support purposes. The app exports every entry whose subsystem starts with
//  "com.katoemba." when the user sends a support email, so what is logged here must be safe to share:
//
//  - NEVER log a password, or anything that contains one (connection settings, attributes, raw command
//    strings). Log only the individual values that are needed, and mark them explicitly as public.
//  - Don't log full file system paths or other personal data. Song URIs and titles are fine.
//  - Keep chatty things (polling, idle, status refreshes) at debug level.
//  - The export only contains notice, error and fault. SwiftMPD logs every command sent at notice and every
//    failed command at error, so the command wrapper below stays at info to avoid duplicates.
//

import Foundation
import os

public enum MPDLog {

    private static let reportedCoverFailures = OSAllocatedUnfairLock(initialState: [String: Date]())

    /// Cover art is loaded in bulk: report failures per host at most once every five minutes, and
    /// neither cancellations nor missing art.
    static func coverFailed(_ logger: Logger, url: URL, error: Error? = nil, status: Int? = nil) {
        if error is CancellationError || (error as? URLError)?.code == .cancelled || status == 404 { return }
        let host = url.host ?? "-"
        let report = reportedCoverFailures.withLock { reported in
            if let last = reported[host], Date().timeIntervalSince(last) < 300 { return false }
            reported[host] = Date()
            return true
        }
        guard report else { return }
        let reason = status.map { "HTTP status \($0)" } ?? error?.localizedDescription ?? "unknown error"
        logger.error("Cover download from \(host, privacy: .public) failed: \(reason, privacy: .public)")
    }
    public static let subsystem = "com.katoemba.mpdconnector"

    /// Player discovery: Bonjour browsing, found/removed/resolved players, manually added players.
    public static let browser = Logger(subsystem: subsystem, category: "browser")
    /// Connecting to, monitoring and disconnecting from a player.
    public static let connection = Logger(subsystem: subsystem, category: "connection")
    /// Commands sent to a player on behalf of the user (control, play queue, playlists, database actions).
    public static let commands = Logger(subsystem: subsystem, category: "commands")
    /// Library queries (albums, artists, search, cover art). Chatty, so mostly debug.
    public static let library = Logger(subsystem: subsystem, category: "library")
    /// Status monitoring.
    public static let status = Logger(subsystem: subsystem, category: "status")

    /// A description of an error that is safe to log. Errors from the MPD library quote the command that failed,
    /// and for the `password` command that quote contains the password itself, so such an error is never
    /// logged verbatim: only its error code is kept.
    public static func describe(_ error: Error) -> String {
        let description = error.localizedDescription
        // "Password missing." is the one legitimate message with that word, and has no command in it.
        guard description != "Password missing.",
              description.range(of: "password \"", options: .caseInsensitive) != nil else {
            return description
        }
        var code = ""
        if let range = description.range(of: "error '[0-9]+'", options: .regularExpression) {
            code = " (" + description[range] + ")"
        }
        return "the password command failed, details redacted\(code)"
    }

    /// Log a command before it is executed, and log a failure if it throws. The details must never contain
    /// a password; callers pass only the individual (non-sensitive) arguments of the command.
    static func logged<T>(_ logger: Logger,
                          level: OSLogType = .info,
                          player: String,
                          _ command: String,
                          _ details: @autoclosure () -> String = "",
                          _ body: () async throws -> T) async throws -> T {
        let details = details()
        logger.log(level: level, "\(player, privacy: .public): \(command, privacy: .public) \(details, privacy: .public)")
        do {
            return try await body()
        }
        catch {
            if error is CancellationError {
                logger.debug("\(player, privacy: .public): \(command, privacy: .public) cancelled")
            }
            else {
                logger.info("\(player, privacy: .public): \(command, privacy: .public) \(details, privacy: .public) failed: \(describe(error), privacy: .public)")
            }
            throw error
        }
    }
}

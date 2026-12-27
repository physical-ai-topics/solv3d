import Foundation
#if canImport(simd) && !PORTABLE
import simd
#endif

public struct SourceLoc: Sendable {
    public let line: Int
    public let col: Int
}

public struct DSLError: Error, CustomStringConvertible, Sendable {
    public let message: String
    public let loc: SourceLoc?
    public let hint: String?

    public init(_ message: String, loc: SourceLoc? = nil, hint: String? = nil) {
        self.message = message
        self.loc = loc
        self.hint = hint
    }

    public var description: String {
        var out = ""
        if let loc {
            out += "line \(loc.line):\(loc.col): "
        }
        out += message
        if let hint {
            out += " (hint: \(hint))"
        }
        return out
    }
}

// MARK: - Tokens

enum TokenKind: Equatable {
    case ident(String)
    case number(Double)
    case string(String)
    case pipe          // |
    case eq            // =
    case eqEq          // ==
    case neq           // !=
    case lt            // <
    case le            // <=
    case gt            // >
    case ge            // >=
    case plus          // +
    case minus         // -
    case star          // *
    case slash         // /
    case lparen        // (
    case rparen        // )
    case lbracket      // [
    case rbracket      // ]
    case lbrace        // {
    case rbrace        // }
    case comma         // ,
    case dot           // .
    case colon         // :
    case newline
    case eof
}

struct Token {
    let kind: TokenKind
    let loc: SourceLoc
}

final class Lexer {
    private let chars: [Character]
    private var idx = 0
    private var line = 1
    private var col = 1

    init(_ source: String) {
        // In Swift a CRLF pair is one Character. Normalize it before reading
        // comments too, so a leading comment cannot swallow the whole file.
        self.chars = source.map { $0 == "\r\n" || $0 == "\r" ? "\n" : $0 }
    }

    private var current: Character? { idx < chars.count ? chars[idx] : nil }
    private func peek(_ offset: Int = 1) -> Character? {
        let j = idx + offset
        return j < chars.count ? chars[j] : nil
    }

    private func advance() -> Character? {
        guard let c = current else { return nil }
        idx += 1
        if c == "\n" { line += 1; col = 1 } else { col += 1 }
        return c
    }

    func tokenize() throws -> [Token] {
        var tokens: [Token] = []
        while let c = current {
            if c == " " || c == "\t" || c == "\r" {
                _ = advance()
                continue
            }
            if c == "#" || (c == "/" && peek() == "/") {
                while let ch = current, ch != "\n" { _ = advance() }
                continue
            }
            if c == "\n" {
                let loc = SourceLoc(line: line, col: col)
                _ = advance()
                if tokens.last?.kind != .newline {
                    tokens.append(Token(kind: .newline, loc: loc))
                }
                continue
            }
            let loc = SourceLoc(line: line, col: col)
            if c.isNumber || (c == "." && (peek()?.isNumber ?? false)) {
                tokens.append(try readNumber(loc: loc))
                continue
            }
            if c.isLetter || c == "_" {
                tokens.append(readIdent(loc: loc))
                continue
            }
            if c == "\"" || c == "'" {
                tokens.append(try readString(quote: c, loc: loc))
                continue
            }

            _ = advance()
            switch c {
            case "|": tokens.append(Token(kind: .pipe, loc: loc))
            case "+": tokens.append(Token(kind: .plus, loc: loc))
            case "-": tokens.append(Token(kind: .minus, loc: loc))
            case "*": tokens.append(Token(kind: .star, loc: loc))
            case "/": tokens.append(Token(kind: .slash, loc: loc))
            case "(": tokens.append(Token(kind: .lparen, loc: loc))
            case ")": tokens.append(Token(kind: .rparen, loc: loc))
            case "[": tokens.append(Token(kind: .lbracket, loc: loc))
            case "]": tokens.append(Token(kind: .rbracket, loc: loc))
            case "{": tokens.append(Token(kind: .lbrace, loc: loc))
            case "}": tokens.append(Token(kind: .rbrace, loc: loc))
            case ",": tokens.append(Token(kind: .comma, loc: loc))
            case ".": tokens.append(Token(kind: .dot, loc: loc))
            case ":": tokens.append(Token(kind: .colon, loc: loc))
            case "=":
                if current == "=" { _ = advance(); tokens.append(Token(kind: .eqEq, loc: loc)) }
                else { tokens.append(Token(kind: .eq, loc: loc)) }
            case "!":
                if current == "=" { _ = advance(); tokens.append(Token(kind: .neq, loc: loc)) }
                else { throw DSLError("unexpected '!'", loc: loc, hint: "use '!=' for inequality") }
            case "<":
                if current == "=" { _ = advance(); tokens.append(Token(kind: .le, loc: loc)) }
                else { tokens.append(Token(kind: .lt, loc: loc)) }
            case ">":
                if current == "=" { _ = advance(); tokens.append(Token(kind: .ge, loc: loc)) }
                else { tokens.append(Token(kind: .gt, loc: loc)) }
            case ";":
                tokens.append(Token(kind: .newline, loc: loc))
            default:
                throw DSLError("unexpected character '\(c)'", loc: loc)
            }
        }
        tokens.append(Token(kind: .eof, loc: SourceLoc(line: line, col: col)))
        return tokens
    }

    private func readNumber(loc: SourceLoc) throws -> Token {
        var s = ""
        while let c = current, c.isNumber || c == "." {
            s.append(c)
            _ = advance()
        }
        if let c = current, (c == "e" || c == "E") {
            s.append(c); _ = advance()
            if let sign = current, (sign == "+" || sign == "-") {
                s.append(sign); _ = advance()
            }
            while let d = current, d.isNumber {
                s.append(d); _ = advance()
            }
        }
        guard var v = Double(s) else {
            throw DSLError("invalid number '\(s)'", loc: loc)
        }
        // Optional unit suffix: mm, cm, m, ml, cm3, deg
        if let c = current, c.isLetter {
            var unit = ""
            while let u = current, u.isLetter || u.isNumber {
                unit.append(u); _ = advance()
            }
            switch unit {
            case "mm": v *= 1e-3
            case "cm": v *= 1e-2
            case "m": break
            case "ml", "cm3": v *= 1e-6
            case "mm3": v *= 1e-9
            case "l", "L": v *= 1e-3
            case "deg": break
            default:
                throw DSLError("unknown unit suffix '\(unit)'", loc: loc, hint: "supported units: mm, cm, m, ml, cm3, mm3, L, deg")
            }
        }
        return Token(kind: .number(v), loc: loc)
    }

    private func readIdent(loc: SourceLoc) -> Token {
        var s = ""
        while let c = current, c.isLetter || c.isNumber || c == "_" {
            s.append(c); _ = advance()
        }
        return Token(kind: .ident(s), loc: loc)
    }

    private func readString(quote: Character, loc: SourceLoc) throws -> Token {
        _ = advance()
        var s = ""
        while let c = current, c != quote {
            if c == "\\" {
                _ = advance()
                if let esc = advance() {
                    switch esc {
                    case "n": s.append("\n")
                    case "t": s.append("\t")
                    default: s.append(esc)
                    }
                }
            } else {
                s.append(c); _ = advance()
            }
        }
        guard current == quote else {
            throw DSLError("unterminated string literal", loc: loc)
        }
        _ = advance()
        return Token(kind: .string(s), loc: loc)
    }
}

// MARK: - AST

public struct CallArg: Sendable {
    public let name: String?
    public let value: Expr
}

public indirect enum Expr: Sendable {
    case number(Double, SourceLoc)
    case string(String, SourceLoc)
    case bool(Bool, SourceLoc)
    case ident(String, SourceLoc)
    case tuple([Expr], SourceLoc)
    case list([Expr], SourceLoc)
    case unary(String, Expr, SourceLoc)
    case binary(String, Expr, Expr, SourceLoc)
    case call(String, [CallArg], SourceLoc)
    case member(Expr, String, SourceLoc)
    case methodCall(Expr, String, [CallArg], SourceLoc)
    case pipe(Expr, String, [CallArg], SourceLoc)
}

public enum CompOp: String, Sendable, Codable {
    case eq = "=="
    case neq = "!="
    case lt = "<"
    case le = "<="
    case gt = ">"
    case ge = ">="
}

public struct ConstraintClause: Sendable {
    public let lhs: Expr
    public let op: CompOp?
    public let rhs: Expr?
    public let text: String
    public let loc: SourceLoc
}

public struct ParamDecl: Sendable {
    public let name: String
    public let defaultExpr: Expr
    public let minExpr: Expr?
    public let maxExpr: Expr?
    public let loc: SourceLoc
}

public struct SolveBlock: Sendable {
    public let vars: [String]
    public let clauses: [ConstraintClause]
    public let loc: SourceLoc
}

public enum Stmt: Sendable {
    case param(ParamDecl)
    case assign(String, Expr, SourceLoc)
    case directive(String, [CallArg], SourceLoc)
    case solve(SolveBlock)
    case ensures([ConstraintClause], SourceLoc)
}

public struct Program: Sendable {
    var assetRoot: URL? = nil
    public let statements: [Stmt]
}

// MARK: - Parser

final class Parser {
    private let tokens: [Token]
    private var idx = 0

    init(_ tokens: [Token]) {
        self.tokens = tokens
    }

    private var cur: Token { tokens[min(idx, tokens.count - 1)] }
    private func peek(_ offset: Int = 1) -> Token { tokens[min(idx + offset, tokens.count - 1)] }
    private func advance() -> Token {
        let t = cur
        if idx < tokens.count - 1 { idx += 1 }
        return t
    }
    private func skipNewlines() {
        while cur.kind == .newline { _ = advance() }
    }

    func parseProgram() throws -> Program {
        var stmts: [Stmt] = []
        skipNewlines()
        while cur.kind != .eof {
            stmts.append(try parseStmt())
            skipNewlines()
        }
        return Program(statements: stmts)
    }

    private func parseStmt() throws -> Stmt {
        let loc = cur.loc
        if case let .ident(kw) = cur.kind {
            if kw == "param" {
                _ = advance()
                guard case let .ident(name) = cur.kind else {
                    throw DSLError("expected parameter name after 'param'", loc: cur.loc)
                }
                _ = advance()
                guard cur.kind == .eq else {
                    throw DSLError("expected '=' after 'param \(name)'", loc: cur.loc)
                }
                _ = advance()
                let defExpr = try parseExpr()
                var minE: Expr? = nil
                var maxE: Expr? = nil
                if case let .ident(inKw) = cur.kind, inKw == "in" {
                    _ = advance()
                    guard cur.kind == .lbracket else {
                        throw DSLError("expected '[' after 'in'", loc: cur.loc, hint: "example: param r = 40mm in [20mm, 80mm]")
                    }
                    _ = advance()
                    minE = try parseExpr()
                    guard cur.kind == .comma else {
                        throw DSLError("expected ',' in parameter range", loc: cur.loc)
                    }
                    _ = advance()
                    maxE = try parseExpr()
                    guard cur.kind == .rbracket else {
                        throw DSLError("expected ']' after parameter range", loc: cur.loc)
                    }
                    _ = advance()
                }
                return .param(ParamDecl(name: name, defaultExpr: defExpr, minExpr: minE, maxExpr: maxE, loc: loc))
            }

            if kw == "solve" {
                _ = advance()
                guard cur.kind == .lparen else {
                    throw DSLError("expected '(' after 'solve'", loc: cur.loc, hint: "example: solve(r, h) { ... }")
                }
                _ = advance()
                var vars: [String] = []
                while cur.kind != .rparen && cur.kind != .eof {
                    guard case let .ident(v) = cur.kind else {
                        throw DSLError("expected parameter name in solve(...)", loc: cur.loc)
                    }
                    vars.append(v); _ = advance()
                    if cur.kind == .comma { _ = advance() }
                }
                guard cur.kind == .rparen else { throw DSLError("expected ')'", loc: cur.loc) }
                _ = advance()
                let clauses = try parseClauseBlock()
                return .solve(SolveBlock(vars: vars, clauses: clauses, loc: loc))
            }

            if kw == "ensures" {
                _ = advance()
                let clauses = try parseClauseBlock()
                return .ensures(clauses, loc)
            }

            // Assignment: name = expr
            if peek().kind == .eq {
                _ = advance()
                _ = advance() // '='
                let expr = try parseExpr()
                return .assign(kw, expr, loc)
            }

            // Top-level directive call: camera(...), light(...), studio(...), render(...)
            if peek().kind == .lparen {
                _ = advance()
                let args = try parseCallArgs()
                return .directive(kw, args, loc)
            }
        }
        throw DSLError("unexpected token at top level", loc: cur.loc, hint: "expected assignment 'name = ...', 'param', 'solve', 'ensures', or directive like 'camera(...)'")
    }

    private func parseClauseBlock() throws -> [ConstraintClause] {
        skipNewlines()
        guard cur.kind == .lbrace else {
            throw DSLError("expected '{' to start block", loc: cur.loc)
        }
        _ = advance()
        var clauses: [ConstraintClause] = []
        skipNewlines()
        while cur.kind != .rbrace && cur.kind != .eof {
            let cloc = cur.loc
            let lhs = try parseExpr()
            var op: CompOp? = nil
            var rhs: Expr? = nil
            switch cur.kind {
            case .eqEq: op = .eq; _ = advance(); rhs = try parseExpr()
            case .neq: op = .neq; _ = advance(); rhs = try parseExpr()
            case .lt: op = .lt; _ = advance(); rhs = try parseExpr()
            case .le: op = .le; _ = advance(); rhs = try parseExpr()
            case .gt: op = .gt; _ = advance(); rhs = try parseExpr()
            case .ge: op = .ge; _ = advance(); rhs = try parseExpr()
            default: break
            }
            let text = Self.describeClause(lhs: lhs, op: op, rhs: rhs)
            clauses.append(ConstraintClause(lhs: lhs, op: op, rhs: rhs, text: text, loc: cloc))
            skipNewlines()
        }
        guard cur.kind == .rbrace else {
            throw DSLError("expected '}' to close block", loc: cur.loc)
        }
        _ = advance()
        return clauses
    }

    private static func describeExpr(_ e: Expr) -> String {
        switch e {
        case let .number(v, _): return String(format: "%.6g", v)
        case let .string(s, _): return "\"\(s)\""
        case let .bool(b, _): return b ? "true" : "false"
        case let .ident(n, _): return n
        case let .call(n, args, _):
            let a = args.map { ($0.name.map { "\($0)=" } ?? "") + describeExpr($0.value) }.joined(separator: ", ")
            return "\(n)(\(a))"
        case let .binary(op, l, r, _):
            return "\(describeExpr(l)) \(op) \(describeExpr(r))"
        case let .member(obj, m, _):
            return "\(describeExpr(obj)).\(m)"
        case let .unary(op, x, _):
            return "\(op)\(describeExpr(x))"
        default: return "<expr>"
        }
    }

    private static func describeClause(lhs: Expr, op: CompOp?, rhs: Expr?) -> String {
        if let op, let rhs {
            return "\(describeExpr(lhs)) \(op.rawValue) \(describeExpr(rhs))"
        }
        return describeExpr(lhs)
    }

    private func parseExpr() throws -> Expr {
        var expr = try parseAddSub()
        while true {
            // Allow multiline pipeline continuation: `\n  | op(...)`
            let savedIdx = idx
            while cur.kind == .newline { _ = advance() }
            if cur.kind == .pipe {
                let ploc = cur.loc
                _ = advance()
                while cur.kind == .newline { _ = advance() }
                guard case let .ident(opName) = cur.kind else {
                    throw DSLError("expected operation name after '|'", loc: cur.loc)
                }
                _ = advance()
                let args: [CallArg]
                if cur.kind == .lparen {
                    args = try parseCallArgs()
                } else {
                    args = []
                }
                expr = .pipe(expr, opName, args, ploc)
            } else {
                idx = savedIdx
                break
            }
        }
        return expr
    }

    private func parseAddSub() throws -> Expr {
        var left = try parseMulDiv()
        while cur.kind == .plus || cur.kind == .minus {
            let loc = cur.loc
            let op = cur.kind == .plus ? "+" : "-"
            _ = advance()
            let right = try parseMulDiv()
            left = .binary(op, left, right, loc)
        }
        return left
    }

    private func parseMulDiv() throws -> Expr {
        var left = try parseUnary()
        while cur.kind == .star || cur.kind == .slash {
            let loc = cur.loc
            let op = cur.kind == .star ? "*" : "/"
            _ = advance()
            let right = try parseUnary()
            left = .binary(op, left, right, loc)
        }
        return left
    }

    private func parseUnary() throws -> Expr {
        if cur.kind == .minus || cur.kind == .plus {
            let loc = cur.loc
            let op = cur.kind == .minus ? "-" : "+"
            _ = advance()
            let v = try parseUnary()
            return .unary(op, v, loc)
        }
        return try parsePostfix()
    }

    private func parsePostfix() throws -> Expr {
        var expr = try parsePrimary()
        while cur.kind == .dot {
            let loc = cur.loc
            _ = advance()
            guard case let .ident(member) = cur.kind else {
                throw DSLError("expected member name after '.'", loc: cur.loc)
            }
            _ = advance()
            if cur.kind == .lparen {
                let args = try parseCallArgs()
                expr = .methodCall(expr, member, args, loc)
            } else {
                expr = .member(expr, member, loc)
            }
        }
        return expr
    }

    private func parsePrimary() throws -> Expr {
        let loc = cur.loc
        switch cur.kind {
        case let .number(v):
            _ = advance()
            return .number(v, loc)
        case let .string(s):
            _ = advance()
            return .string(s, loc)
        case let .ident(name):
            _ = advance()
            if name == "true" { return .bool(true, loc) }
            if name == "false" { return .bool(false, loc) }
            if cur.kind == .lparen {
                let args = try parseCallArgs()
                return .call(name, args, loc)
            }
            return .ident(name, loc)
        case .lparen:
            _ = advance()
            skipNewlines()
            if cur.kind == .rparen {
                _ = advance()
                return .tuple([], loc)
            }
            let first = try parseExpr()
            skipNewlines()
            if cur.kind == .comma {
                var items = [first]
                while cur.kind == .comma {
                    _ = advance(); skipNewlines()
                    if cur.kind == .rparen { break }
                    items.append(try parseExpr())
                    skipNewlines()
                }
                guard cur.kind == .rparen else { throw DSLError("expected ')'", loc: cur.loc) }
                _ = advance()
                return .tuple(items, loc)
            }
            guard cur.kind == .rparen else { throw DSLError("expected ')'", loc: cur.loc) }
            _ = advance()
            return first
        case .lbracket:
            _ = advance()
            skipNewlines()
            var items: [Expr] = []
            while cur.kind != .rbracket && cur.kind != .eof {
                items.append(try parseExpr())
                skipNewlines()
                if cur.kind == .comma { _ = advance(); skipNewlines() }
            }
            guard cur.kind == .rbracket else { throw DSLError("expected ']'", loc: cur.loc) }
            _ = advance()
            return .list(items, loc)
        default:
            throw DSLError("unexpected token in expression", loc: loc)
        }
    }

    private func parseCallArgs() throws -> [CallArg] {
        guard cur.kind == .lparen else { throw DSLError("expected '('", loc: cur.loc) }
        _ = advance()
        skipNewlines()
        var args: [CallArg] = []
        while cur.kind != .rparen && cur.kind != .eof {
            if case let .ident(name) = cur.kind, peek().kind == .eq {
                _ = advance()
                _ = advance()
                let v = try parseExpr()
                args.append(CallArg(name: name, value: v))
            } else {
                let v = try parseExpr()
                args.append(CallArg(name: nil, value: v))
            }
            skipNewlines()
            if cur.kind == .comma {
                _ = advance()
                skipNewlines()
            }
        }
        guard cur.kind == .rparen else { throw DSLError("expected ')'", loc: cur.loc) }
        _ = advance()
        return args
    }
}

public enum DSLParser {
    public static func parse(_ source: String, file: String? = nil) throws -> Program {
        let lexer = Lexer(source)
        let tokens = try lexer.tokenize()
        let parser = Parser(tokens)
        var program = try parser.parseProgram()
        if let file, file != "-" { program.assetRoot = URL(fileURLWithPath:file).deletingLastPathComponent() }
        return program
    }
}

extension ConstraintClause {
    var checksMesh: Bool {
        if case .call("watertight", _, _) = lhs { return true }
        return false
    }

    // Metrics take part names, whereas a bare identifier outside a call is a parameter.
    var partNames: Set<String> {
        func references(_ e: Expr) -> Set<String> {
            switch e {
            case .call(_, let args, _):
                return Set(args.compactMap { arg in
                    if case let .ident(key, _) = arg.value { return key }
                    return nil
                })
            case .member(.ident(let key, _), _, _): return [key]
            case .binary(_, let a, let b, _): return references(a).union(references(b))
            case .unary(_, let a, _): return references(a)
            default: return []
            }
        }
        return references(lhs).union(rhs.map(references) ?? [])
    }
}

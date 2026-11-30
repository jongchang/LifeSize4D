import XCTest
import simd
@testable import ScenePath

func assertClose<V: SIMD>(_ a: V, _ b: V, _ tol: Float, _ message: String = "", file: StaticString = #filePath, line: UInt = #line)
where V.Scalar == Float {
    let d = ((a - b) * (a - b)).sum().squareRoot()
    XCTAssertLessThanOrEqual(d, tol, "\(a) vs \(b) (diff \(d)) \(message)", file: file, line: line)
}

func assertClose(_ a: Float, _ b: Float, _ tol: Float, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertLessThanOrEqual(abs(a - b), tol, "\(a) vs \(b) \(message)", file: file, line: line)
}

func floor(_ x: Float, _ z: Float) -> FloorPoint { FloorPoint(x, z) }

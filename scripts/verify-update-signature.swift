import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4,
      let publicKey = Data(base64Encoded: arguments[2]),
      let signature = Data(base64Encoded: arguments[3]),
      let signingKey = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
else {
    fatalError("Usage: verify-update-signature <archive> <public-key> <signature>")
}

let archive = try Data(contentsOf: URL(fileURLWithPath: arguments[1]), options: .mappedIfSafe)
guard signingKey.isValidSignature(signature, for: archive) else {
    FileHandle.standardError.write(Data("Archive signature does not match Pressure's public key.\n".utf8))
    exit(1)
}
print("Archive signature verified with Pressure's public key.")

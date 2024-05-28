import Foundation
import Tagged

/// Provides a string name for a type, including specified generics.
public protocol TypeNamed {
    typealias TypeName = Tagged<TypeNamed, String>
}

public extension TypeNamed {
    var typeName: TypeName {
        TypeName(String(describing: type(of: self)))
    }

    static var typeName: TypeName {
        TypeName(String(describing: self))
    }
}

/// Keep a map of type name registration
var visualTags: [TypeNamed.TypeName: String] = [:]
let visualTagsLock = NSLock()
public extension TypeNamed {
    /// This is a decorative visual tag to allow quick eyeballing of messages and their handling.
    var visualTag: String {
        visualTagsLock.withLock {
            if let tag = visualTags[self.typeName] {
                return tag
            } else {
                let tag = String.randomEmoji()
                visualTags[self.typeName] = tag
                return tag
            }
        }
    }
}

import Foundation
import Synchronization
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

/// Each type name gets one emoji for its whole life, so log lines are easy to eyeball.
private let visualTags = Mutex<[TypeNamed.TypeName: String]>([:])

public extension TypeNamed {
    /// This is a decorative visual tag to allow quick eyeballing of messages and their handling.
    var visualTag: String {
        let name = typeName
        return visualTags.withLock { tags in
            if let tag = tags[name] {
                return tag
            }
            let tag = String.randomEmoji()
            tags[name] = tag
            return tag
        }
    }
}

import Foundation

// A focus change suspends insertion without changing its destination. IMK
// clients can outlive individual fields, so the editor must also verify the
// active controller and get a fresh selection immediately before insertion.
@MainActor final class VoiceOrigin {
    private weak var client:AnyObject?
    private let pid:pid_t
    private let bundle:String
    private let range:NSRange

    init?(client:AnyObject,pid:pid_t,bundle:String,range:NSRange) {
        guard pid>0,!bundle.isEmpty,
              range.location>=0,range.location != NSNotFound,
              range.length>=0,range.length != NSNotFound,
              range.location<=Int.max-range.length else{return nil}
        self.client=client
        self.pid=pid
        self.bundle=bundle
        self.range=range
    }

    var isAlive:Bool {client != nil}

    func owns(_ candidate:AnyObject?) -> Bool {
        guard let client,let candidate else{return false}
        return client === candidate
    }

    func matches(client:AnyObject?,pid:pid_t?,bundle:String,range:NSRange?,secure:Bool)->Bool {
        guard !secure,let original=self.client,let client else{return false}
        return client===original && pid==self.pid && bundle==self.bundle && range==self.range
    }
}

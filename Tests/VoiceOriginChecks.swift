import Foundation

@MainActor func voiceOriginChecks() {
    let app="org.example.editor"
    let caret=NSRange(location:7,length:0)
    let selection=NSRange(location:7,length:3)
    let first=NSMutableString(string:"editor")
    let second=NSMutableString(string:"editor")
    precondition(first == second && first !== second)
    let origin=VoiceOrigin(client:first,pid:23,bundle:app,range:caret)!
    precondition(origin.isAlive && origin.owns(first) && !origin.owns(second) && !origin.owns(nil))
    precondition(origin.matches(client:first,pid:23,bundle:app,range:caret,secure:false))
    precondition(!origin.matches(client:second,pid:23,bundle:app,range:caret,secure:false))
    precondition(!origin.matches(client:nil,pid:23,bundle:app,range:caret,secure:false))
    precondition(!origin.matches(client:first,pid:nil,bundle:app,range:caret,secure:false))
    precondition(!origin.matches(client:first,pid:24,bundle:app,range:caret,secure:false))
    precondition(!origin.matches(client:first,pid:23,bundle:app+".other",range:caret,secure:false))
    precondition(!origin.matches(client:first,pid:23,bundle:app,range:nil,secure:false))
    precondition(!origin.matches(client:first,pid:23,bundle:app,range:selection,secure:false))
    precondition(!origin.matches(client:first,pid:23,bundle:app,range:NSRange(location:8,length:0),secure:false))
    precondition(!origin.matches(client:first,pid:23,bundle:app,range:caret,secure:true))
    precondition(origin.matches(client:first,pid:23,bundle:app,range:caret,secure:false))

    let selected=VoiceOrigin(client:first,pid:23,bundle:app,range:selection)!
    precondition(selected.matches(client:first,pid:23,bundle:app,range:selection,secure:false))
    precondition(!selected.matches(client:first,pid:23,bundle:app,range:caret,secure:false))
    precondition(VoiceOrigin(client:first,pid:0,bundle:app,range:caret)==nil)
    precondition(VoiceOrigin(client:first,pid:23,bundle:"",range:caret)==nil)
    for invalid in [NSRange(location:NSNotFound,length:0),NSRange(location:0,length:NSNotFound),
                    NSRange(location:-1,length:0),NSRange(location:0,length:-1),
                    NSRange(location:Int.max-1,length:2)] {
        precondition(VoiceOrigin(client:first,pid:23,bundle:app,range:invalid)==nil)
    }

    // A released client cannot authorize a replacement, even with matching
    // metadata, and two nil references must never count as an identity match.
    var transient:NSObject?=NSObject()
    let closed=VoiceOrigin(client:transient!,pid:23,bundle:app,range:caret)!
    transient=nil
    precondition(!closed.isAlive)
    precondition(!closed.matches(client:nil,pid:23,bundle:app,range:caret,secure:false))
    precondition(!closed.matches(client:first,pid:23,bundle:app,range:caret,secure:false))
}

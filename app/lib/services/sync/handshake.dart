/// What to do when a WebRTC signaling `hello` arrives from another member.
enum HelloAction {
  /// We create the WebRTC offer.
  initiate,

  /// We answer with a hello addressed to the sender, so that the sender
  /// (whose device hash sorts lower) knows we exist and creates the offer.
  replyHello,

  /// Nothing to do.
  ignore,
}

/// Decides how to react to a `hello`.
///
/// Only the peer with the lower device hash creates the offer, so two peers
/// never both offer. A broadcast hello means the sender has just (re)joined
/// the group channel and has no connection state, so we must always react
/// to it. If we are the higher hash we reply with a targeted hello; without
/// that reply, a peer that joined after our own broadcast hello went out
/// would never learn we are online and the pair would never connect.
///
/// A targeted hello is only ever sent by a higher-hash peer asking us to
/// initiate (after its reply, or after a dropped connection), so it is
/// ignored while we already have a live connection to that peer. Targeted
/// hellos are never answered with another hello, which rules out loops.
HelloAction decideHelloAction({
  required String selfHash,
  required String senderHash,
  required bool isBroadcast,
  required bool peerAlive,
}) {
  final weInitiate = selfHash.compareTo(senderHash) < 0;
  if (isBroadcast) {
    return weInitiate ? HelloAction.initiate : HelloAction.replyHello;
  }
  if (peerAlive || !weInitiate) return HelloAction.ignore;
  return HelloAction.initiate;
}

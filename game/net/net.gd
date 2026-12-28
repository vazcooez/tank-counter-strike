class_name Net
extends Node
## Every remote call between server and clients. The node must be called "Net" on both sides.
## `host` handles calls on the server, `guest` handles them on a client.
## Keep this list of calls unchanged: an old game must still be able to say hello and be told to
## update. New features travel through `request` and `event`.

var host: Object
var guest: Object

## info: {name, team (0, 1 or 2 = spectator), kind, key (to rejoin), password}
@rpc("any_peer", "call_remote", "reliable")
func hello(protocol: int, info: Dictionary) -> void:
	if host:
		host.on_hello(multiplayer.get_remote_sender_id(), protocol, info)

@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func input(data: PackedByteArray) -> void:
	if host:
		host.on_input(multiplayer.get_remote_sender_id(), data)

@rpc("any_peer", "call_remote", "reliable")
func request(kind: String, data: Dictionary) -> void:
	if host:
		host.on_request(multiplayer.get_remote_sender_id(), kind, data)

@rpc("authority", "call_remote", "reliable")
func refused(reason: String) -> void:
	if guest:
		guest.on_refused(reason)

@rpc("authority", "call_remote", "reliable")
func welcome(info: Dictionary) -> void:
	if guest:
		guest.on_welcome(info)

@rpc("authority", "call_remote", "unreliable_ordered", 1)
func snapshot(data: PackedByteArray) -> void:
	if guest:
		guest.on_snapshot(data)

@rpc("authority", "call_remote", "reliable", 2)
func event(kind: String, data: Dictionary) -> void:
	if guest:
		guest.on_event(kind, data)

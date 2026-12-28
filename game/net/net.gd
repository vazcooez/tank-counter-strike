class_name Net
extends Node
## Every remote call between server and clients. The node must be called "Net" on both sides.
## `host` handles calls on the server, `guest` handles them on a client.

var host: Object
var guest: Object

@rpc("any_peer", "call_remote", "reliable")
func hello(protocol: int, player_name: String, team: int, kind: int) -> void:
	if host:
		host.on_hello(multiplayer.get_remote_sender_id(), protocol, player_name, team, kind)

@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func input(data: PackedByteArray) -> void:
	if host:
		host.on_input(multiplayer.get_remote_sender_id(), data)

@rpc("any_peer", "call_remote", "reliable")
func respawn(kind: int) -> void:
	if host:
		host.on_respawn(multiplayer.get_remote_sender_id(), kind)

@rpc("authority", "call_remote", "reliable")
func refused(reason: String) -> void:
	if guest:
		guest.on_refused(reason)

@rpc("authority", "call_remote", "reliable")
func welcome(id: int, map_slug: String, server_name: String) -> void:
	if guest:
		guest.on_welcome(id, map_slug, server_name)

@rpc("authority", "call_remote", "reliable")
func roster(list: Array) -> void:
	if guest:
		guest.on_roster(list)

@rpc("authority", "call_remote", "unreliable_ordered", 1)
func snapshot(data: PackedByteArray) -> void:
	if guest:
		guest.on_snapshot(data)

@rpc("authority", "call_remote", "reliable", 2)
func event(kind: String, data: Dictionary) -> void:
	if guest:
		guest.on_event(kind, data)

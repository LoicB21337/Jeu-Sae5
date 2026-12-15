extends SceneTree

const DEFAULT_PORT := 3000
const MAX_CLIENTS := 2

var players: Array[int] = []
var session: Node


func _initialize() -> void:
	# A CHANGER !!!!
	var port := _get_port()

	# WebSocket (et non plus ENet/UDP) : seul transport possible dans un navigateur.
	# Sur la VM, Caddy reçoit le wss:// des joueurs sur le port 443 et le relaie
	# ici en ws:// ; le pare-feu n'ouvre pas les ports des salles à l'extérieur.
	var peer := WebSocketMultiplayerPeer.new()
	var err := peer.create_server(port)
	if err != OK:
		push_error("Impossible de démarrer le serveur sur le port %d (erreur %d)" % [port, err])
		quit(1)
		return

	# Session est un autoload : il existe aussi côté serveur et sert de relais
	# pour l'état du menu d'attente (maître, échange de rôles, déconnexions).
	session = root.get_node_or_null("Session")

	var mp := get_multiplayer()
	mp.multiplayer_peer = peer
	mp.peer_connected.connect(_on_peer_connected)
	mp.peer_disconnected.connect(_on_peer_disconnected)

	print("Serveur démarré sur le port %d (max %d joueurs)" % [port, MAX_CLIENTS])

	# Charge la map si elle existe (même scène que chez les clients)
	if ResourceLoader.exists("res://Scenes/level.tscn"):
		var game: Node = load("res://Scenes/level.tscn").instantiate()
		root.add_child(game)

	# Marqueur explicite émis une fois la boucle principale démarrée, donc quand
	# le serveur peut réellement traiter les connexions. L'ancien message reste émis
	# plus tôt pour ne pas allonger POST /rooms ; ce marqueur sert de filet de
	# sécurité si l'orchestrateur ne voit pas l'ancien.
	process_frame.connect(_announce_ready.bind(port), CONNECT_ONE_SHOT)


func _announce_ready(port: int) -> void:
	print("READY port=%d" % port)


func _on_peer_connected(id: int) -> void:
	# ENet limitait lui-même le nombre de joueurs ; WebSocket non : un pair en trop
	# est refusé ici, sans être compté (l'orchestrateur lit les lignes ci-dessous).
	if players.size() >= MAX_CLIENTS:
		print("Connexion refusée : salle pleine (pair %d)" % id)
		_refuse_peer.call_deferred(id)
		return
	players.append(id)
	if session:
		session.add_player(id)
	print("Joueur connecté : %d (%d/%d)" % [id, players.size(), MAX_CLIENTS])


func _refuse_peer(id: int) -> void:
	var mp := get_multiplayer()
	if mp.multiplayer_peer and mp.get_peers().has(id):
		mp.multiplayer_peer.disconnect_peer(id)


func _on_peer_disconnected(id: int) -> void:
	if not players.has(id):
		return  # pair refusé (salle pleine) : jamais compté
	players.erase(id)
	if session:
		session.remove_player(id)
	print("Joueur déconnecté : %d (%d/%d)" % [id, players.size(), MAX_CLIENTS])


func _get_port() -> int:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--port="):
			return int(arg.get_slice("=", 1))
	return DEFAULT_PORT

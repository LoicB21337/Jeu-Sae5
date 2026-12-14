extends SceneTree

const DEFAULT_PORT := 3000
const MAX_CLIENTS := 2

var players: Array[int] = []
var session: Node


func _initialize() -> void:
	# A CHANGER !!!!
	var port := _get_port()

	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(port, MAX_CLIENTS)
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
	# ENet peut réellement traiter les connexions. L'ancien message reste émis
	# plus tôt pour ne pas allonger POST /rooms ; ce marqueur sert de filet de
	# sécurité si l'orchestrateur ne voit pas l'ancien.
	process_frame.connect(_announce_ready.bind(port), CONNECT_ONE_SHOT)


func _announce_ready(port: int) -> void:
	print("READY port=%d" % port)


func _on_peer_connected(id: int) -> void:
	players.append(id)
	if session:
		session.add_player(id)
	print("Joueur connecté : %d (%d/%d)" % [id, players.size(), MAX_CLIENTS])


func _on_peer_disconnected(id: int) -> void:
	players.erase(id)
	if session:
		session.remove_player(id)
	print("Joueur déconnecté : %d (%d/%d)" % [id, players.size(), MAX_CLIENTS])


func _get_port() -> int:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--port="):
			return int(arg.get_slice("=", 1))
	return DEFAULT_PORT

#!/bin/bash
# Arrête la base locale. Les données sont conservées pour le prochain lancement.

cd "$(dirname "$0")/.." || exit 1
docker compose down
read -r -p "Base arrêtée. Appuyer sur Entrée pour fermer..."

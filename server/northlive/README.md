# NorthLive pour XtremFlow

Petit service qui prépare les chaînes NorthLive pour l'appli.

Toutes les 27 minutes, il :
1. lit le catalogue webflix.life (TV en direct, ~930 chaînes) ;
2. demande à northlive.lol une URL avec un jeton frais pour chaque serveur de chaque chaîne ;
3. teste chaque URL et retire les flux morts ;
4. publie le résultat sur `http://<hôte>:8095/channels.json`.

Une collecte complète prend environ 15 minutes. Le dernier catalogue reste servi pendant la suivante
et il est gardé dans le volume `/data`, donc il survit à un redémarrage.

## Déploiement (Portainer)
- Stack Git : dépôt `R0m1k3/xtremobile`, fichier `server/northlive/docker-compose.yml`.
- Variable de stack `NORTHLIVE_ACCESS_KEY` : une clé au choix (recommandé si le port est exposé).
- Dans l'appli : Réglages → NorthLive → `http://192.168.1.16:8095/channels.json?key=<clé>`.

## Format
```json
{"generated_at": 1795810574, "refresh_minutes": 27, "total_channels": 700, "total_streams": 800,
 "channels": [{"id": "northlive:100-comedy", "name": "100% Comedy", "country": "France",
   "categories": ["Divertissement"], "logo": "https://…",
   "servers": [{"label": "Serveur 1", "url": "https://…m3u8?pt=…", "expires_at": 1795814165}]}]}
```
`expires_at` est l'échéance du jeton (environ 1 h) : le lecteur rouvre le flux avec une URL fraîche
90 secondes avant. Seuls les serveurs qui ont répondu sont listés, le principal en premier.

## Tester en local
```sh
PORT=18080 DATA_DIR=/tmp/northlive python3 -I northlive_server.py
curl -s localhost:18080/health
```

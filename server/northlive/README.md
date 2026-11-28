# NorthLive pour XtremFlow

Petit service qui prépare les chaînes NorthLive pour l'appli.

Il tourne en continu :
1. il lit le catalogue webflix.life (TV en direct, environ 930 chaînes) ;
2. pour chaque serveur de chaque chaîne, il demande un jeton à northlive.lol et teste le flux aussitôt ;
3. il publie sur `http://<hôte>:8095/channels.json` les chaînes et les serveurs qui répondent.
   Les flux morts n'y figurent pas.

Une passe complète prend environ 40 minutes (northlive.lol limite le débit), puis la suivante démarre.
Premier essai (28/11/2026) : 762 chaînes en ligne sur 929, 189 flux morts retirés.
Le dernier catalogue est gardé dans le volume `/data` et survit à un redémarrage. Au tout premier
démarrage, la liste est vide pendant la première passe.

Le jeton se prend au moment de regarder : `GET /play?id=<id>&server=<slug>` renvoie une URL neuve
(environ 0,5 s). Pendant la lecture, l'appli en redemande une toutes les 27 minutes, bien avant
l'échéance du jeton (1 h).

## Déploiement (Portainer)
- Stack Git : dépôt `R0m1k3/xtremobile`, fichier `server/northlive/docker-compose.yml`.
- Variable de stack `NORTHLIVE_ACCESS_KEY` : une clé au choix (recommandé si le port est exposé).
- Dans l'appli : Réglages → NorthLive → `http://192.168.1.16:8095/channels.json?key=<clé>`.

## Format
`/channels.json` :
```json
{"generated_at": 1795810574, "total_channels": 762, "total_streams": 1170,
 "channels": [{"id": "northlive:100-comedy", "name": "100% Comedy", "country": "France",
   "categories": ["Divertissement"], "logo": "https://…",
   "servers": [{"label": "Serveur 1", "slug": "100-comedy"}]}]}
```
`/play?id=northlive:100-comedy` :
```json
{"id": "northlive:100-comedy", "label": "Serveur 1", "slug": "100-comedy",
 "url": "https://…m3u8?…", "expires_at": 1795814165}
```
Le serveur principal est listé en premier. `/play` reprend le même jeton tant qu'il lui reste plus de 35 minutes.

## Tester en local
```sh
PORT=18080 DATA_DIR=/tmp/northlive python3 -I northlive_server.py
curl -s localhost:18080/health
```

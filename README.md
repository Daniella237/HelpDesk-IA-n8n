# HelpDesk IA - Northwind Industries

Support informatique automatisé avec **n8n**, **Baserow** et **Google Gemini** : un collaborateur remplit un formulaire, l'IA classe la demande, un technicien est attribué et une réponse est préparée, puis envoyée après validation humaine.

## Démarrage

Prérequis : Docker Desktop, Git et une clé Gemini gratuite ([Google AI Studio](https://aistudio.google.com/apikey)).

```bash
git clone https://github.com/Daniella237/HelpDesk-IA-n8n.git
cd HelpDesk-IA-n8n
cp .env.example .env
```

Dans `.env`, renseigner `GEMINI_API_KEY` et remplacer les valeurs `change-me`, puis :

```bash
docker compose up -d
```

Cette commande démarre les services, crée les tables et les données Baserow, puis importe et publie les 8 workflows. Le premier démarrage prend plusieurs minutes. Il est terminé quand `docker compose logs -f n8n` affiche `Import done, starting n8n`.

## Adresses

- **Formulaire** : http://localhost:5678/form/northwind-it-helpdesk-new-request
- **Chat** : http://localhost:5678/webhook/6a1f0c2e-0050-4a51-9a10-f0f0f0f0f005/chat
- **n8n** : http://localhost:5678 (compte à créer à la première ouverture)
- **Baserow** : http://localhost:8080
- **Mailpit**, qui reçoit les mails envoyés : http://localhost:8026

## Bases de données

**Baserow (données du HelpDesk)**

- Adresse : http://localhost:8080
- E-mail : `admin@northwind.local` (`BASEROW_ADMIN_EMAIL`)
- Mot de passe : valeur de `BASEROW_ADMIN_PASSWORD` dans `.env`
- Espace de travail : `Northwind`
- Base : `HelpDesk`
- Tables : `Collaborators`, `Technicians`, `Tickets`, `Replies`, `KnowledgeBase`, `AuditLog`, `WeeklyReports`

**PostgreSQL (données internes de n8n)**

- Hôte : `postgres`, port `5432`, accessible seulement depuis Docker
- Base : `n8n` (`POSTGRES_DB`)
- Utilisateur : `n8n` (`POSTGRES_USER`)
- Mot de passe : valeur de `POSTGRES_PASSWORD` dans `.env`

## Fonctionnalités

- **W1, formulaire** : crée le ticket, le classe avec l'IA, détecte les doublons et attribue le technicien compétent le moins chargé.
- **W2, lancé par W1** : rédige une réponse à partir de la base de connaissances et l'envoie seulement après validation humaine.
- **W3, toutes les heures** : relance avant l'échéance SLA et passe les tickets dépassés en `late`.
- **W4, vendredi à 17 h** : envoie au DSI le rapport de la semaine.
- **W5, chat (bonus)** : répond aux questions à partir des données Baserow, en citant ses sources.
- **W0, erreur d'un workflow** : journalise l'erreur et prévient l'administrateur.

Si l'IA est indisponible, les workflows qui l'utilisent suivent une branche de repli. Les actions importantes sont tracées dans la table `AuditLog`.

## Résultat attendu

Formulaire de demande :

![Formulaire de demande rempli](docs/screenshots/01-form.png)

Après l'envoi de cette demande, Mailpit reçoit trois mails : l'accusé de réception au demandeur, l'alerte « URGENT P1 » et la demande de validation de la réponse au technicien.

![Les trois mails reçus dans Mailpit](docs/screenshots/02-mailpit.png)

Le ticket est créé dans Baserow (ligne 7), classé `network` et `P1` :

![Ticket dans la table Tickets de Baserow](docs/screenshots/03-ticket.png)

Dans n8n, l'exécution de W1 montre en vert le chemin suivi :

![Exécution de W1 dans n8n](docs/screenshots/04-w1-execution.png)

Si le même demandeur renvoie le même sujet dans la journée, W1 complète le ticket existant au lieu d'en créer un deuxième :

![Mail confirmant l'ajout au ticket existant](docs/screenshots/09-duplicate.png)

Pour une autre demande (Outlook), le technicien a approuvé le brouillon de W2 et le demandeur reçoit la réponse :

![Réponse validée reçue par le demandeur](docs/screenshots/06-reply.png)

W3 relance les techniciens quand un délai SLA approche ou est dépassé :

![Relances SLA reçues dans Mailpit](docs/screenshots/08-sla.png)

Le rapport hebdomadaire de W4 est envoyé au DSI :

![Rapport hebdomadaire reçu dans Mailpit](docs/screenshots/05-weekly-report.png)

Le chat W5 répond à partir de la base de connaissances et cite l'article utilisé :

![Réponse du chat W5 avec sa source](docs/screenshots/07-chat.png)

## Commandes utiles

Arrêter sans perdre les données :

```bash
docker compose stop
```

Appliquer un changement de `.env` :

```bash
docker compose up -d
```

Importer les workflows après un `git pull` :

```bash
docker compose restart n8n
```

Exporter les workflows modifiés dans n8n :

```bash
docker compose exec -T n8n sh /opt/helpdesk/export-inside.sh
```

Recréer les données de démonstration :

```bash
docker compose run --rm seed --reset
docker compose restart n8n
```

`docker compose down -v` efface toutes les données, y compris le compte n8n.

## Documentation

- [Architecture et choix techniques](docs/ARCHITECTURE.md)
- [Prompts, modèle et paramètres](docs/PROMPTS.md)

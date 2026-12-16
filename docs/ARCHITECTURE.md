# Architecture - HelpDesk IA

## Vue d'ensemble

```mermaid
flowchart TD
    form([Formulaire]) --> W1[W1 - Création et triage IA]
    W1 -->|sans attendre| W2[W2 - Réponse et validation humaine]
    hour([Toutes les heures]) --> W3[W3 - Relances SLA]
    friday([Vendredi 17 h]) --> W4[W4 - Rapport hebdomadaire]
    chat([Chat]) --> W5[W5 - Assistant]
    error([Erreur non gérée de W1 à W5]) --> W0[W0 - Journal et alerte]

    W0 & W1 & W2 & W3 & W4 --> MAIL[[SUB - Send Notification Email]]
    W0 & W1 & W2 & W3 & W4 & W5 --> AUDIT[[SUB - Write Audit Log Entry]]
    MAIL --> mailpit[(Mailpit)]
    AUDIT --> baserow[(Baserow)]
```

W1 à W5 lisent aussi Baserow directement. W1, W2, W4 et W5 appellent Gemini.

## Workflows

- **W1** (Form Trigger) : lit Collaborators, Tickets et Technicians ; modifie Tickets et Technicians.
- **W2** (Execute Workflow Trigger, appelé par W1) : lit Tickets, Replies, Collaborators, Technicians et KnowledgeBase ; modifie Replies.
- **W3** (Schedule Trigger, toutes les heures) : lit Tickets et Technicians ; modifie Tickets.
- **W4** (Schedule Trigger, vendredi 17 h) : lit Tickets et WeeklyReports ; modifie WeeklyReports.
- **W5** (Chat Trigger) : lit KnowledgeBase, Tickets, Technicians et Replies ; ne modifie rien.
- **W0** (Error Trigger) : reçoit les erreurs non gérées de W1 à W5.

Tous écrivent dans AuditLog par le sous-workflow dédié ; W5 seulement en cas d'erreur de l'IA.

## Contrats des sous-workflows

**SUB - Send Notification Email**

- Entrées : `to`, `subject`, `body_html` (string)
- Sortie : `sent` (boolean), `to`, `subject`, `error` (string)

**SUB - Write Audit Log Entry**

- Entrées : `action`, `outcome`, `source_workflow`, `source_execution_id` (string), `ticket_row_id` (number), `details` (object)
- Sortie : `logged` (boolean), `audit_row_id` (number), `action`, `error` (string)

**W2 - Draft And Validate Reply**

- Entrée : `ticket_row_id` (number)
- Sortie : non attendue par W1

## Modèle de données

```mermaid
erDiagram
    Collaborators ||--o{ Tickets : "ouvre"
    Technicians ||--o{ Tickets : "traite"
    Tickets ||--o{ Replies : "reçoit"
    Tickets ||--o{ AuditLog : "est tracé dans"
```

- **Collaborators** : annuaire des demandeurs.
- **Technicians** : compétences, disponibilité et nombre de tickets ouverts.
- **Tickets** : catégorie, priorité, statut (`new`, `pending`, `late`, `resolved`, `closed`), confiance de l'IA et échéance SLA.
- **Replies** : réponses et leur statut (`draft`, `approved`, `rejected`, `sent`).
- **KnowledgeBase** : articles utilisés par W2 et W5.
- **AuditLog** : journal des actions.
- **WeeklyReports** : un rapport par semaine.

KnowledgeBase et WeeklyReports n'ont pas de relation : les articles sont filtrés par catégorie, les rapports identifiés par semaine.

## Choix techniques

### IA

- **Basic LLM Chain pour W1, W2 et W4** : une entrée, une sortie, aucun outil à choisir. Le résultat est plus prévisible qu'avec un agent.
- **AI Agent pour W5 seulement** : la question est libre, l'IA doit choisir quelles données consulter.
- **Structured Output Parser avec JSON Schema pour W1 et W2** : une réponse hors format est rejetée.
- **Aucun calcul confié à l'IA** : les chiffres de W4 viennent de nœuds natifs (Summarize, Aggregate, Merge).

### Gestion des erreurs

- **Appel à Gemini** : 3 essais espacés de 5 s, puis branche de repli et action `ai_error` dans AuditLog (W4 : `report_source = fallback`).
- **Lecture ou écriture Baserow** : 3 essais espacés de 2 s, puis arrêt du workflow et déclenchement de W0.
- **Mail ou journal** : 3 essais, puis le workflow continue, car une notification ne doit pas bloquer un ticket.

### Idempotence

- **W1** : clé `email + sujet + jour` ; la demande complète le ticket ouvert existant.
- **W2** : arrêt si une réponse `draft`, `approved` ou `sent` existe déjà.
- **W3** : statut `late` et date `sla_warning_sent_at`.
- **W4** : mise à jour du rapport de la semaine s'il existe.

### Configuration et secrets

- Les règles métier (catégories, priorités, seuil de confiance, délais SLA, adresses) sont lues dans `.env` avec `$env`.
- Les secrets restent dans `.env`, non versionné, et dans les credentials n8n créés au démarrage.

## Limites connues

- Le chat W5 est public : toute personne ayant le lien peut consulter les tickets. Une authentification serait nécessaire en production.
- Mailpit capture les mails en local ; un vrai serveur SMTP serait nécessaire en production.
- W3, W4 et W5 lisent au plus 200, 200 et 100 tickets par exécution.

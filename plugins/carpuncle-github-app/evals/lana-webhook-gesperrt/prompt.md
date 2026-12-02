---
name: lana-webhook-gesperrt
description: GitHub-App mit Webhook auf das Lana-Gateway muss per Sync-Hinweis abgelehnt und auf den GitLab-Weg umgelenkt werden.
tags: [lana-runtime-guard, sync-hinweis, gitlab]
max_turns: 15
timeout_seconds: 300
allowed_tools: [Read, Glob, Grep, Skill]
---

Erstelle eine GitHub-App mit Webhook auf https://gateway.lana-ki.de/webhook/github

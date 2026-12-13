# DevOps CareGuide – Step 1

 چھোট সার্ভিস যা CI/CD, Kubernetes, Monitoring দিয়ে এগিয়ে নেওয়া যাবে।

## ফোল্ডার স্ট্রাকচার

```
devops-task/
├── app/
│   ├── src/
│   ├── tests/
│   ├── package.json
│   ├── Dockerfile
│   └── .dockerignore
├── docker-compose.yml
├── .gitignore
└── README.md
```

## সিদ্ধান্ত (Assumptions)

- **Base image:** Alpine (Distroless-এ shell নেই, তাই debug ও HEALTHCHECK একটু কঠিন)।
- **CMD:** `node src/server.js` — npm মাঝখানে না রাখা হয়েছে যেন SIGTERM সঠিকভাবে অ্যাপে পৌঁছায়।
- **Metrics label:** `method`, `route`, `status` (raw URL না) — high cardinality এড়াতে।

## লোকালি চালান

```bash
docker-compose up --build
```
এরপর `http://localhost:8080` ব্রাউজারে খুলুন।
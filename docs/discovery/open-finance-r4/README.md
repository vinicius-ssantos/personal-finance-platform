# Discovery R4 — contrato HTTP/JSON e autenticação (2026-12-02)

Issue #35; investigação irmã nfse-automation#19. Nenhuma conta conectada, chamada externa, mudança na main ou aprovação de implementação.

## Fontes
- https://docs.pluggy.ai/en/reference/authentication — POST /auth, clientId/clientSecret, apiKey por 2h.
- https://docs.pluggy.ai/en/reference/basic-concepts — v2 com cursor, next contém filtros; investimentos têm paginação por número.
- https://docs.pluggy.ai/pt/reference/transaction/transactions-list-by-cursor — GET /v2/transactions, accountId, next.
- https://docs.pluggy.ai/en/docs/guides/meu-pluggy-personal-use — consentExpiresAt, listas vazias na expiração, itens espelhados.
- https://docs.pluggy.ai/en/docs/connections/resources — resourcesCollectedAt e statusDetail; coleta de recursos não equivale a produto armazenado.
- https://docs.pluggy.ai/en/docs/security/credentials — segredos somente no servidor, reciclagem de API key.
- https://v2.docs.pluggy.ai/en/reference/rate-limits — limites por endpoint/IP/minuto.

## Evidência executada
Pacote R3 descompactado: 7 checksums verificados, 18 Java HTTP + 12 SQLite + 19 Python = 49/49 regressão. Nova POC Python stdlib com ThreadingHTTPServer em 127.0.0.1, payload JSON sintético, Decimal e clock injetado; 10/10 testes unittest, um teste possui 9 subcenários.
SHA-256 fonte pluggy_contract_poc.py: 053585ab6222fd5becfb5e09b5f0f9f005ab2b75835b63e38f811d9108780ce1
SHA-256 contract.log: 9b6c3a30f8b49700103160de719f28e77414a89902bbd048e3111d8ddc63e9c9
SHA-256 regression.log: 943b25ab3ffa4791c62d74ffa70f670384565b0a3dd4cc6b4c0dc0e6ec85f962
Reprodução local: python pluggy_contract_poc.py. Código e logs entregues em artefato da conversa, não armazenados neste branch.

Casos: 24 chamadas concorrentes de key em 8 threads geram 1 POST auth; renovação aos 6900s; 401 com refresh único; 401 persistente limitado; 429 com Retry-After numérico; 503 com duas tentativas adicionais; 403 não repetido; paginação com Decimal; ingestão válida; fail-closed para expirado, revogado durante leitura, vazio, next externo, filtro alterado, ciclo, amount ausente, duplicata conflitante e redirect. Limite corpo 1MB e 20 páginas no protótipo.

## Limites e decisões
Contrato alinhado a endpoints documentados, fixtures parciais, não conformance integral ou sandbox. Python, não JVM; lock apenas intra-instância; token sem persistência, sem rotação do clientSecret; sleep simulado, sem jitter, Retry-After data HTTP ou budget global; query allowlist limitada ao caso accountId/after; não cobre outras combinações de filtros. Antes/depois do Item igual não prova snapshot consistente. Vazio inesperado preserva estado anterior; distinguir revogação e política de eliminação de dados, não reter indefinidamente. Não há commit persistente de staging/status, mapeamento de recursos, investimento, conta ou isolamento entre tenants. POC de transações não é snapshot patrimonial. Próximo: contratos completos e testes JVM, staging PostgreSQL, validação da cobertura, sandbox sem dados reais, consentimento e termos PJ. Release 0.1 preservada.

## Resultado
GO para continuar discovery. DEFER integração real. Sem alteração de requisitos ou escopo.

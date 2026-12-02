# Discovery R8 — proposta de mudança OpenSpec (não normativa)
Data: 2026-12-02. Issue #35. Status: PROPOSED / DEFER implementação de produção.
Change ID candidato: add-read-only-open-finance-ingestion. Este documento é uma minuta de discovery; não altera a especificação canônica, não constitui change OpenSpec validado e não altera a Release 0.1.

## Evidência e fontes verificadas
- https://docs.pluggy.ai/en/reference/account/accounts-list — GET /accounts, filtro itemId e tipo BANK/CREDIT; envelope page/total/totalPages/results. Não presumir que o endpoint de contas aceite parâmetros de paginação não documentados.
- https://docs.pluggy.ai/en/docs/products/accounts — disponível, contábil, bloqueado, investimento automático, cartão e cheque especial são conceitos distintos. Itaú PF/PJ, BB PF/PJ e Banrisul PF/PJ têm exceção documentada: investimento automático já integra balance; não adicionar novamente. Para Open Finance, balance do cartão representa limite usado; não equivaler automaticamente à dívida vencida ou saldo da fatura.
- https://docs.pluggy.ai/en/reference/investment/investments-list — GET /investments, itemId, page/pageSize, envelope numerado.
- https://docs.pluggy.ai/en/reference/investment/investment-transactions-list — movimentos de investimento paginados, distintos de posição.
- https://docs.pluggy.ai/en/docs/products/investments — amount bruto, balance líquido, quantidade/preço/data de referência, retirada dependente de subtipo. Em Open Finance, amountProfit e taxas históricas de performance retornam null; rate/rateType/fixedAnnualRate são remuneração contratada, não rendimento realizado. Não deduzir retorno por falta de campos.
- https://docs.pluggy.ai/en/docs/connections/resources — resourcesCollectedAt null indica lista nunca coletada; vazio após coleta indica ausência de compartilhamento sob consentimento, não patrimônio zero. AVAILABLE não comprova registro armazenado; verificar statusDetail por produto e endpoints. PENDING_AUTHORISATION exige ação bancária.
- https://docs.pluggy.ai/en/docs/products/transactions — cursor /v2/transactions, até 500 por página, terminal next=null; createdAtFrom captura registros tardios, não combinar com dateFrom; updates/deletes também exigem tratamento. IDs em geral estáveis dentro do item, reconexão muda IDs e requer reconciliação por providerId + atributos sem merge ambíguo.
- https://docs.pluggy.ai/en/docs/open-finance/rate-limits — limites de coleta por produto, detalhes e posições possuem frequências diferentes; não assumir mesma data nem forçar refresh.
- https://docs.pluggy.ai/pt/docs/guides/meu-pluggy-personal-use — até cinco conexões pessoais, sem uso comercial, atualização diária, sem refresh manual, autorização anual; listas vazias após expiração, itemId pode mudar, sandbox separado.

## Rastreabilidade normativa existente
Fonte: docs/specification/PRODUCT-SPECIFICATION.md, seção 81 (Open Finance futuro, consentimento/token lifecycle/secrets/sync/deduplicação/provider mapping/threat model/custos/fallback); INV-001–009, FR-SNAPSHOT-001–006, FR-IDEMP-001–005, INV-018 e NFR-RECON-DET-001–003, INV-025. Release 0.1 (#16) não depende de Open Finance. Nenhuma renumeração ou substituição de requisitos.

## Proposta — capabilities e cenários (IDs provisórios)
OF-01 Read-only provider port. O adapter SHALL declarar capacidades, escopo PF/PJ, moeda, produto, versão de mapping e limite. When provedor ausente, revogado ou desativado, then importação PDF e consulta local continuam. Não usar API de pagamentos ou escrita de dados no provedor.
OF-02 Coleta e consentimento. Given autorização válida e item explicitamente cadastrado, when coleta iniciar, then registrar início/fim, consentExpiresAt, health e freshness por produto; se expirado/indeterminado ou recursos pendentes, bloquear promoção do lote afetado. Revogação observada invalida publicação posterior e acesso/retention segue política específica; não confundir revogação remota ainda desconhecida com garantia instantânea.
OF-03 Manifesto. Given resposta paginada, when coletar investimento, then validar ordem, totais, contagem, identidade/escopo e evidência de cada página; para transações usar cursor, allowlist, limite, next terminal, sem totalPages inventado. Detectar mudança de metadados, duplicatas, ciclos e interrupção; não promover lote incompleto. Contagem e terminal não provam consistência temporal do provedor.
OF-04 Normalização. Given balance null, then Unknown; zero explícito distinto. Preservar moeda e decimal sem float/double, saldo disponível/contábil, cartão, posição bruta/líquida, remuneração contratada e qualidade separados; não somar campos que se sobrepõem nem usar FX 1:1. Bloquear moeda ausente/não suportada e ativo ambíguo.
OF-05 Reconciliação. Given PDF e API da mesma conta/ativo/data/moeda, then comparar por campo com política versionada; falta de dados e diferença de data não são zeros nem erros automaticamente; diferenças materiais e identidade ambígua impedem confirmação. Importação/API gera candidatos e preview; commit atômico, idempotente, histórico imutável e ponteiro efetivo, conforme regras existentes. Não converter toda sincronização automaticamente em snapshot confirmado.
OF-06 Eventos e identidade. Given PENDING->POSTED, atualização tardia, deleção ou reconexão, then versionar observação por identidade interna estável, sourceRef e revisão; processar created/updated/deleted e recuperar falhas por polling/reconciliação; não identificar transação apenas por valor/data. Sem dupla contagem PF/PJ ou transferência própria.
OF-07 Segurança. Secrets externos, token lifecycle e single-flight; logs mínimos, sem credenciais/PII, backup/restauração, revogação/purge, autorização e modelo de ameaças. MCP somente leitura futuro, sem exposição de documentos ou segredos. Sem túnel público nesta etapa.
OF-08 Operação. Health por produto, last successful sync, idade da fonte, limites e falhas explícitos; distinguir NOT_SHARED, UNKNOWN, PENDING_AUTHORIZATION, COLLECTION_ERROR e EXPECTED_DATA_MISSING. Nenhum deles autoriza inferir saldo zero.

## ADRs candidatas
A. Adapter neutro + PDF como fallback; rejeitar substituição prematura pelo Securo (AGPL/MIT e requisitos distintos).
B. Separar observação externa de snapshot efetivo; confirmação e evidências continuam canônicas.
C. Coleta incremental + reconciliação por produto; revogação e retenção separadas de ingestão.
D. Finance Platform concentra observações; NFS-e fornece recebíveis mínimos e consome evidências permitidas por contrato versionado, sem banco compartilhado.
Status de todas: PROPOSTA, sujeita à validação nativa e termos.

## Evidência R8 executada
[pluggy_contract_probe.py](https://github.com/vinicius-ssantos/personal-finance-platform/blob/bcbe822a46571e8ac423ba2d2c8e58e7a25e961d/docs/discovery/open-finance-r8/pluggy_contract_probe.py), commit bcbe822, Python stdlib no WSL do computador autorizado; Windows python indisponível (exit 9009), nova execução via wsl.exe -e python3 - com conteúdo do commit retornou 12/12 OK, 0.002s, R8_EXIT=0, processo 31852. Reproduzir python3 pluggy_contract_probe.py. Testes de semântica de saldo/conta/cartão, bruto/líquido, remuneração, Decimal, null/zero, moeda ausente, paginação incompleta/duplicada/item divergente e seis diagnósticos de vazio. Não testa HTTP externo, schema completo, API sandbox, autenticação, datas reais, performance, persistência ou identidade entre itens; flags diagnósticas são entradas sintéticas e não garantem evidência real. Sem aggregate total ou confirmação automática.

## Plano e gates
G1 PASS parcial: R2–R8 demonstram regras sintéticas, PostgreSQL, concorrência e harness JVM isolado; código de produção e testes nativos NÃO TESTADOS.
G2 PENDENTE: sandbox oficial separado, credenciais de teste provisionadas com consentimento, contrato completo, cenários de recursos/coleta e atualização/reconexão.
G3 PENDENTE: comparação privada PF Banco Inter API x PDF mesmo recorte, cobertura por produto/campo, BRL/USD, tolerâncias justificadas; sem dados reais no Git/CI.
G4 PENDENTE: threat model, retenção/revogação, custo e licença; confirmação PJ separada.
G5 PENDENTE: proposta formal OpenSpec/ADR no padrão do repo, mapa de requisitos, testes Kotlin/JDK25/Gradle/Testcontainers e CI; só após release/decisão formal.
G6 PENDENTE: entrega gradual por capability e rollback para PDF. Nenhuma dependência de produção agora.
Decisão: GO discovery e preparação de sandbox; DEFER adoção e expansão da Release 0.1. Sem credenciais, dados reais, alterações na main ou contato ao suporte. Referência: nfse-automation#19.

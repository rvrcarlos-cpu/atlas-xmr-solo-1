# Teste reservado ao laboratório pessoal remoto

Não executar no computador da empresa nem no GitHub Actions com esta receita. Este roteiro é pendente. Usar VM/máquina autorizada, com Windows licenciado, rede desconectada e conta padrão. Não instalar serviços, drivers ou conceder privilégios para huge pages. A configuração fornecida usa AES por software, uma thread, pools vazios e MSR/huge pages desativados.

Após revisão estática e antivírus, registrar o SHA-256 antes da execução. No laboratório, consultar versão e ajuda, depois usar:

```powershell
./xmrig.exe --config=offline-config.json --bench=1M --threads=1 --algo=rx/0
```

Não adicionar --submit, --verify, semente customizada, carteira, pool ou daemon. Guardar o log até aparecer `benchmark finished` e a soma. A referência desta revisão para RX_0, 1M, uma thread e entrada padrão é `3DF47B0A427C93D9`, extraída de `src/backend/common/benchmark/BenchState_test.h`. Comparar explicitamente: a saída colorida e o código de retorno não bastam. Encerrar normalmente com Ctrl+C após o resultado; o programa pode permanecer aberto aguardando comando. Definir tempo máximo de ensaio adequado antes do teste e registrar uma interrupção por limite como inconclusiva.

Repetir sem AES-NI/AVX no modelo de CPU da VM, confirmando flags do convidado, e no i3-550 real. Forçar `hw-aes=false` numa CPU moderna testa o caminho de software, mas não detecta todas as instruções incompatíveis que poderiam existir nas dependências. Confirmar ausência de UAC, serviço/driver novo, tráfego de rede e erro de instrução ilegal. O manifesto asInvoker sozinho não demonstra todos esses pontos.

Complementar com vetores oficiais independentes, testes de dependências e análise humana. Registrar versão do Windows: o alvo não inclui garantia de suporte a Windows antigo. Se o antivírus bloquear, interromper e solicitar análise pelo [portal oficial da Microsoft](https://www.microsoft.com/en-us/wdsi/filesubmission) ou do fornecedor efetivamente utilizado. Não presumir falso positivo e não contornar.

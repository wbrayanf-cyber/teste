# WQ Files 0.9.93 — interface External iOS com API

Projeto-fonte adaptado da versão anterior do WQ. O código GPL-3.0-or-later e avisos originais permanecem.

## Login e catálogo

- Tela preta/vermelha com o ícone original do usuário, chave, entrada nativa e link de acesso.
- Validação POST no Worker de licenças do External, utilizando o IDFV real do WQ, validade (inclusive vitalícia), status da chave, proteção de cache e sessão WebSocket.
- O catálogo 3105 e o endpoint de versão são consultados com os mesmos cabeçalhos autenticados do External. Downloads são conferidos pelo SHA-256 informado quando disponível; o formato .3105 é validado. O cache é protegido por AES-GCM com a chave fornecida pela API, mantida em memória.
- Sincronização por eventos `sync_ready`, `catalog_changed`, `license_changed`, e `stats_updated`, reconexão com espera progressiva e heartbeat pela própria conexão. Não existe consulta HTTP periódica de 30 segundos.
- No primeiro acesso baixa o catálogo; quando existe cache válido, usa-o e verifica a revisão após a conexão. Catálogo vazio requer confirmação independente. O manifesto anterior permanece quando a atualização falha.
- A chave é guardada no Keychain. A sessão fecha por bloqueio, pausa, expiração, desvinculação ou perda prolongada da conexão.
- A interface usa as cinco abas e os filtros fornecidos pelo usuário. Pacotes com senha ficam em Outros até ser possível decodificá-los, e precisam da senha legítima para aplicar. O botão Atualizar permite sincronização manual.
- A versão mantém o WQ Files como explorador original acessível após login. As ações originais de Atalhos do WQ não foram modificadas; não são parte deste gate de interface.

## Aplicar / restaurar — somente projetos locais

Os pacotes .3105 usam o mesmo formato de projeto e a mesma criptografia; o novo aplicativo não procura containers de terceiros e não transporta o motor de exploração ou de injeção do External. Os botões do catálogo online substituem e restauram **arquivos de uma cópia de projeto que você controla**, já existente em:

`Arquivos > WQ Files > WQ External > Projetos locais > identificador-do-projeto > caminho-relativo`

Use o menu da conta para preparar a pasta de projetos. A estrutura da própria cópia deve corresponder às regras do pacote, com os arquivos originais já presentes. O pacote não cria destinos fora desse workspace, não usa os mecanismos de acesso do WQ para aplicar patches em outros apps, não segue links simbólicos e não substitui arquivos que não existem. O recibo de transação e os backups são preservados em Application Support para recuperação, mesmo após mudanças no catálogo. Se algum alvo for modificado externamente à transação, a restauração para e preserva o original.
 
Arquivos importados manualmente continuam usando Ativar/Desativar como movimentação local da versão anterior. O estado de transações online é lido dos recibos, e o menu conta permite restaurar as cópias locais.

## Compilação

O ZIP é projeto-fonte, não IPA pronta. A compilação real exige macOS/Xcode. O WQ mantém os entitlements e o processo de assinatura ad-hoc originais; em CodeMagic, use o workflow `wq-external-ios` ou no macOS:

```sh
chmod +x build.sh tests/*.sh
bash build.sh
```

A IPA gerada ainda precisa ser assinada pelo usuário e testada num dispositivo. O IDFV desta app pode ser diferente do IDFV do External; o servidor pode contar o WQ como outro dispositivo, de acordo com a política da chave. Nenhum ID é falsificado.

A integração é baseada no contrato do código External fornecido nesta conversa; não foram feitas tentativas ao servidor com chaves reais. O sistema de publicação de versão/atualização obrigatória da IPA e o endpoint de fotos de skins não foram transplantados nesta etapa.

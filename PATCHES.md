# Patches locais — WQ Files 0.9.93

## Criar um pacote com arquivo e destino

1. No design novo, abra a quinta aba **Patches**. No design clássico, abra **Patches** em Ferramentas.
2. Toque em **+ → Criar pacote de patch**.
3. Selecione um arquivo de até 64 MiB e informe o caminho relativo completo, por exemplo `dados/config.bin`.
4. Toque em **Criar**. No menu de compartilhamento do iOS, escolha **Salvar em Arquivos** ou compartilhe o arquivo `.wqpatch`.

O pacote guarda o nome do arquivo, os dados binários do arquivo e o caminho relativo de destino. O formato é próprio do WQ; não é necessário digitar o destino novamente ao importar. Cada pacote contém um arquivo. O checksum detecta corrupção acidental, mas não autentica seu autor.

## Importar e usar

- Toque em **+ → Importar arquivo ou pacote** e escolha o arquivo `.wqpatch`. Ele entra na lista como inativo e já mostra o destino informado na criação.
- Também é possível importar um arquivo comum: o app pede o destino como antes.
- O destino sempre fica no diretório local do próprio WQ: `Documents/PatchTargets/dados/config.bin`. Esse diretório pode ser acessado pelo app Arquivos quando o compartilhamento de documentos estiver disponível.
- **Ativar** grava o arquivo escolhido, guardando previamente o original se houver.
- **Desativar** restaura o original ou remove apenas o arquivo criado pelo patch. O registro e o backup persistem entre execuções do aplicativo.
- Deslize para a esquerda em um patch inativo para excluir seu registro (respeita a opção Permitir exclusão).
- Pacotes inválidos, corrompidos, acima do tamanho permitido ou com caminhos inválidos são recusados. Destinos duplicados e links também são recusados. Se o arquivo ativo tiver sido alterado fora da aba, a restauração não sobrescreve essa alteração automaticamente.
- A função é local; não utiliza acesso a contêineres externos ou a diretórios do sistema, não exige novo servidor nem faz requisições de rede.

## Testes

Os testes de pacote (codificação, decodificação, conteúdo binário, checksum, tamanho, caminhos inválidos), destino, comparação, substituição, restauração e rejeição de links foram executados em Linux. Os testes de localização passaram. A suíte completa depende de Xcode e ferramentas macOS (como xcrun e plutil); o build e os testes de interface precisam ser executados no ambiente macOS/CodeMagic antes da distribuição.

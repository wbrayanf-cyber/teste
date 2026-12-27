# Patches — WQ Files 0.9.93

## Nova integração com Apps

Na aba **Apps**, toque no aplicativo → **Importar como backup… → Importar como patch…**. O WQFiles abre a aba Patches já com esse aplicativo selecionado, sem precisar procurar o aplicativo novamente. Escolha um arquivo ou pacote, selecione a pasta autorizada e confirme o caminho relativo. Também é possível começar diretamente pela aba Patches.

Os dois fluxos usam a mesma fila serial `wq_io()`, o mesmo seletor nativo de pasta `wq_present_folder_picker`, a mesma função de leitura coordenada `WQAppsCoordinatePickedImport` e o mesmo núcleo de escrita e sincronização `WQDurableIO`. Os registros, o arquivo importado e o backup de segurança de Patches são gravados e verificados antes da alteração do destino. A rotina de restauração completa de Apps não é chamada para um patch de arquivo individual: ela pode substituir pastas inteiras, enquanto Patches deve tocar somente no arquivo escolhido. A seleção do app em Apps não substitui a autorização de escrita do iOS.

## Criar e aplicar um patch

1. Abra **Patches** (no design clássico, em Ferramentas) e toque em **+ → Criar patch / importar pacote**.
2. Selecione um arquivo comum de até 64 MiB ou um pacote `.wqpatch`.
3. Selecione o aplicativo na lista reaproveitada da aba **Apps**. Se ainda não houver lista carregada, abra Apps para carregá-la ou informe o nome manualmente.
4. No seletor nativo **Arquivos** do iOS, selecione a pasta de destino que o aplicativo disponibiliza com autorização de gravação. Não é feita uma cópia da pasta. A identidade da lista Apps serve para nomear o patch; a seleção da pasta no Arquivos é que concede acesso. Confirme que ela pertence ao aplicativo escolhido.
5. Na configuração do destino, informe o caminho do arquivo **relativo à pasta selecionada**. Exemplo: selecionando a pasta `Documents/dados`, digite `config.bin`. A pasta pai precisa existir; não acrescente novamente o caminho da pasta selecionada. Toque em **Adicionar**.
6. **Ativar** guarda o conteúdo e as permissões POSIX básicas do original, registra o estado e grava diretamente no destino autorizado. **Desativar** restaura esses dados ou remove somente o arquivo criado pelo patch se não havia original.

A aba não solicita escapes de sandbox, não usa as rotas de concessão de acesso do WQAccess e não usa o nome do aplicativo para deduzir um caminho privado. O iOS e o provedor do Arquivos determinam quais pastas podem ser abertas e escritas. Se o aplicativo não expuser a pasta com autorização de escrita, o patch não pode ser aplicado. Não há redirecionamento para Documents/PatchTargets, nem tentativa alternativa no armazenamento do WQFiles. O conteúdo importado e o backup ficam privados no registro do patch para poder restaurar após reabrir o WQFiles.

## Permissão, restauração e segurança

- Antes de criar o registro e de cada aplicação/restauração, valida-se a autorização, a pasta e sua identidade, o caminho relativo e a permissão de gravação. O acesso permanece aberto durante a operação coordenada pelo iOS. A escrita real pode falhar por restrições adicionais do provedor, espaço, segurança ou concorrência: o erro é mostrado e o backup é preservado conforme o estado do registro.
- São rejeitados caminhos absolutos, componentes `..`, links simbólicos e hard links, destinos duplicados, arquivos não regulares e pastas não existentes. Não há criação automática de subpastas para novos patches.
- O registro guarda um bookmark do seletor para o próximo uso. Se o iOS revogar a autorização, deslize para a direita sobre o patch e escolha **Autorizar pasta novamente**. Selecione exatamente a mesma pasta; se sua identidade mudou, o backup antigo não é aplicado nela e permanece preservado.
- A substituição usa um arquivo temporário e renomeação atômica no mesmo diretório. O conteúdo e as permissões POSIX básicas são preservados na restauração; não é um backup completo de atributos estendidos, proprietário ou metadados específicos do provedor. Nem todo provedor do Arquivos oferece as operações POSIX necessárias. Evite alterar o destino simultaneamente em outro app.
- Se um arquivo ativo for alterado fora de Patches, a restauração não sobrescreve silenciosamente essa alteração. Registros pendentes de uma operação interrompida podem ser recuperados se o conteúdo for reconhecido.
- Deslize à esquerda para excluir apenas um patch inativo, respeitando a opção Permitir exclusão.
- Registros antigos aparecem como **Patch local antigo**. Mantêm o destino original para permitir a restauração dos backups anteriores. Para usar a nova lógica, desative um registro antigo, remova-o e crie um novo com a pasta escolhida.

## Criar e compartilhar um pacote

Use **+ → Criar pacote de patch** para exportar o arquivo e um caminho relativo para um `.wqpatch`. A autorização e o caminho absoluto do dispositivo não são exportados. Na importação, selecione o aplicativo e a pasta autorizada, revise o caminho sugerido e adicione o patch. O checksum detecta corrupção acidental, não autentica o autor. Um pacote não instala nem aplica nada por si só.

## Verificação

A resolução por descritores, gravação/restauração, remoção de arquivo criado, permissões, rejeição de links e caminhos inválidos, formato do pacote e localização têm testes de regressão. A suíte completa do projeto e o build da IPA exigem macOS/Xcode. O fluxo de autorização de pasta e de reautorização precisa ser validado em um iPhone real com a pasta exposta pelo aplicativo de destino.

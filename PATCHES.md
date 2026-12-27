# Patches — WQ Files 0.9.93

## Mesmo diretório de dados mostrado por Apps

Patches reaproveita o caminho real do **Data Folder** já exibido em **Apps** ou em **Início → Dados de apps**, sem iniciar outra enumeração. A identidade e o caminho de dados são metadados, não uma autorização de escrita. Aplicativos com caminhos conflitantes são excluídos da seleção até a lista ser atualizada, para não escolher outro contêiner por engano.

1. Abra **Patches → + → Criar patch / importar pacote**.
2. Selecione o aplicativo na lista. Se ainda não houver uma lista, carregue **Apps** ou **Dados de apps** primeiro.
3. Informe a pasta relativa ao **Data Folder** mostrado na tela (por exemplo, `Documents/dados`). Deixe em branco para selecionar a raiz.
4. Toque em **Importar arquivos** e selecione o arquivo ou pacote. Confirme o caminho relativo completo, incluindo o nome. Para pacotes, o caminho sugerido pode ser ajustado antes de salvar.
5. Se já houver uma autorização válida salva por outro patch do mesmo app que abranja o arquivo, ela é reutilizada. Caso contrário, selecione a pasta exata no seletor **Arquivos**, se o iOS a disponibilizar para acesso autorizado. A pasta deve ser o Data Folder ou uma subpasta que contenha o arquivo. Não pode ser uma pasta de outro app, um ancestral do Data Folder, uma cópia nem um redirecionamento.
6. **Ativar** verifica identidade, permissão e conteúdo, guarda uma cópia verificada do original e grava diretamente na pasta de destino autorizada. **Desativar** restaura o conteúdo original ou remove apenas o arquivo criado pelo patch.

Também há um atalho **Criar patch nesta pasta** no menu do navegador de dados quando a pasta aberta pertence a um aplicativo da lista já carregada. Ele preenche o mesmo aplicativo e o caminho relativo mostrado pelo navegador. A entrada **Apps → Importar como backup… → Importar como patch…** continua disponível com o app preselecionado. Ambos usam a mesma validação da aba Patches.

A opção separada **Outra pasta autorizada** preserva a criação de patches genéricos em pastas fornecidas pelo Arquivos, sem associá-las ao Data Folder de um app instalado.

## Integração da importação

O navegador de dados e Patches reutilizam o mesmo seletor de arquivos copiados (`WQFileImportPicker`). Apps e Patches reutilizam a fila serial `wq_io()`, leitura coordenada do item importado (`WQAppsCoordinatePickedImport`), seletor de pasta `wq_present_folder_picker` e primitivas de escrita durável `WQDurableIO`. O patch usa a sua própria transação de arquivo individual para garantir backup e restauração, sem chamar a restauração de um contêiner inteiro nem os mecanismos de acesso privilegiado do navegador. Não há redirecionamento para a pasta interna do WQFiles; somente o conteúdo preparado e a cópia original ficam no registro privado para recuperação.

**Limite de autorização:** um caminho exibido no navegador não é, isoladamente, uma autorização concedida pelo sistema. A aba Patches requer uma autorização válida e verificável do iOS para o destino. Se não houver uma que abranja o Data Folder exato, ou se a gravação falhar, não aplica o patch. A disponibilidade de pastas privadas no seletor Arquivos depende do sistema e do aplicativo de destino.

## Permissão, restauração e segurança

- A autorização de escrita, a identidade das pastas e o caminho são validados na criação e em cada aplicação/restauração. O acesso permanece aberto durante a operação coordenada. Se a escrita real falhar por restrição do provedor, espaço, concorrência etc., o erro é mostrado e os dados de recuperação são preservados.
- São rejeitados caminhos absolutos no campo relativo, componentes `..`, links simbólicos e hard links, destinos duplicados, arquivos não regulares e pastas não existentes. Não há criação automática de subpastas para novos patches.
- Se o iOS revogar a autorização, deslize à direita sobre o patch e use **Autorizar pasta novamente**. Selecione exatamente a mesma pasta. Se sua identidade mudou, o backup antigo não é aplicado nela.
- A substituição usa arquivo temporário e renomeação atômica no mesmo diretório. São preservados conteúdo e permissões POSIX básicas, não um backup completo de atributos estendidos, proprietário ou metadados específicos do provedor. Nem todo provedor do Arquivos oferece as operações POSIX necessárias. Evite alterar o destino simultaneamente.
- Se um arquivo ativo for alterado fora de Patches, não é sobrescrito silenciosamente. Operações interrompidas são recuperadas quando o conteúdo é reconhecido.
- Deslize à esquerda para excluir somente um patch inativo, respeitando Permitir exclusão.
- Registros antigos continuam com seu destino original para possibilitar restauração. Para mudar o destino, desative o patch antigo, remova-o e crie um novo. Patches anteriormente criados usando outra pasta autorizada não são migrados automaticamente.

## Criar e compartilhar um pacote

Use **+ → Criar pacote de patch** para exportar o arquivo e um caminho relativo para um `.wqpatch`. A autorização e o caminho absoluto não são exportados. O checksum detecta corrupção acidental, não autentica o autor. O pacote não instala nem aplica nada por si só.

## Verificação

Os testes cobrem o vínculo do destino exato, rejeição de pastas de outro app, caminhos absolutos ou inválidos, substituição, restauração, permissões, links, formato de pacote e integração da interface. Os testes portáteis e as verificações estáticas podem ser executados em Linux. A suíte completa, o build da IPA e a validação do seletor de autorização exigem macOS/Xcode e um iPhone.

# ferramentas-mac

Ferramentas que eu uso para mudar como o macOS funciona.
Os apps instalados ficam em `~/Applications/Utensílios` (com um atalho em `~/Utensílios`).

## Ferramentas

| Ferramenta | O que faz | Origem |
|---|---|---|
| [MesaTab](MesaTab/) | ⌘+Tab que mostra só os apps da mesa (Space) atual | feito aqui |
| [LinearMouse](https://linearmouse.app) | Ajustes de mouse (rolagem, aceleração, botões) | terceiros |

> Por que `~/Applications/Utensílios` e não `~/Utensílios`? Alguns apps (como o LinearMouse)
> só aceitam rodar de dentro de uma pasta chamada `Applications` e se movem sozinhos se não estiverem.

## MesaTab

Substitui o ⌘+Tab do macOS por um que mostra **só os apps com janela na mesa atual**.
Ao trocar de app, ele traz a janela daquela mesa, sem pular para outra mesa.

- Pede só **Acessibilidade** (para capturar o ⌘+Tab e focar janelas).
- **Não** pede Gravação de Tela: não tira foto nem lê o conteúdo das janelas, só sabe de qual app cada janela é.
- Não acessa a internet.

### Atalhos

| Tecla | Ação |
|---|---|
| ⌘+Tab / ⌘+⇧+Tab | Próximo / anterior |
| ← / → | Navegar |
| Soltar ⌘ ou Enter | Trocar para o app |
| Esc | Cancelar |
| Q / H (com ⌘ segurado) | Fechar / ocultar o app selecionado |

### Compilar e instalar

Precisa do Xcode (ou das Command Line Tools).

```bash
cd MesaTab
./build.sh install   # compila, instala em ~/Applications/Utensílios e abre
```

Na primeira vez, libere o MesaTab em **Ajustes do Sistema → Privacidade e Segurança → Acessibilidade**.
Ele já se configura para abrir ao iniciar o Mac (dá para desligar no ícone da barra de menus).

### Se o ⌘+Tab parar de funcionar

O MesaTab desliga o ⌘+Tab original enquanto está aberto e religa ao sair.
Se ele fechar de forma inesperada, abra de novo, ou restaure o original com:

```bash
~/Applications/Utensílios/MesaTab.app/Contents/MacOS/MesaTab --restore
```

### Limitações

- Apps ocultos (⌘+H) ou minimizados não aparecem, porque não têm janela visível na mesa.
- Em campos de senha o macOS bloqueia a captura de teclado, então o ⌘+Tab não funciona ali.

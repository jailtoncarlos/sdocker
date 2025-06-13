#!/usr/bin/env bash
#
# script: build-combined-dockerfile.sh
#
# Descrição:
#   Permite ao usuário selecionar, em ordem, quais estágios (Dockerfiles) incluir
#   num único Dockerfile multi‐stage. Os arquivos originais estão em ../dockerfiles/python.
#   Ao final, gera “Dockerfile.combined” contendo apenas os estágios escolhidos,
#   removendo qualquer ARG que não seja necessário para um FROM em algum estágio,
#   tornando o resultado mais limpo.
#
# Pressupostos:
#   • Este script deve ser executado com Bash (versão ≥ 4.0).
#   • Cada Dockerfile segue o padrão:
#       ARG <VAR>=<valor-padrão opcional>
#       FROM ${<VAR>} AS <stage-name>
#       ...
#
# Uso:
#   1. Posicione-se num diretório onde deseja gerar “Dockerfile.combined”.
#   2. Garanta que ../dockerfiles/python exista e contenha todos os Dockerfile-*.
#   3. Execute: ./build-combined-dockerfile.sh
#   4. Siga o menu interativo e selecione os números correspondentes.
#   5. Ao fim, “Dockerfile.combined” será criado no diretório atual.
#

# ---------------------------------------------------------
# 0. Verificação de Shell
# ---------------------------------------------------------
if [ -z "$BASH_VERSION" ] || [ "${BASH_VERSION%%.*}" -lt 4 ]; then
  echo "Erro: este script requer Bash versão ≥ 4.0." >&2
  exit 1
fi

set -euo pipefail

# ---------------------------------------------------------
# 1. Configuração inicial: localização dos Dockerfiles e mapeamentos
# ---------------------------------------------------------

# Diretório onde residem os Dockerfiles originais
DOCKERFILES_DIR="../dockerfiles/python"

# Verifica se o diretório existe
if [[ ! -d "$DOCKERFILES_DIR" ]]; then
  echo "Erro: não encontrou o diretório '$DOCKERFILES_DIR'." >&2
  exit 1
fi

# 1.1. Associação Dockerfile → nome do estágio (alias “AS <stage>”)
declare -A STAGE_NAME
STAGE_NAME["Dockerfile-python-runtime"]="python-runtime"
STAGE_NAME["Dockerfile-python-build"]="python-build"
STAGE_NAME["Dockerfile-python-build-full"]="python-build-full"
STAGE_NAME["Dockerfile-python-wkhtmltopdf"]="python-wkhtmltopdf"
STAGE_NAME["Dockerfile-python-playwright"]="python-playwright"
STAGE_NAME["Dockerfile-python-chrome"]="python-chrome"
STAGE_NAME["Dockerfile-python-nodejs"]="python-nodejs"
STAGE_NAME["Dockerfile-python-user"]="python-user"
STAGE_NAME["Dockerfile-python-app"]="python-app"

# 1.2. Associação Dockerfile → nome da variável ARG de origem para cada estágio
declare -A VAR_NAME
VAR_NAME["Dockerfile-python-runtime"]="PYTHON_IMAGE"
VAR_NAME["Dockerfile-python-build"]="PYTHON_RUNTIME_IMAGE"
VAR_NAME["Dockerfile-python-build-full"]="PYTHON_BUILD_IMAGE"
VAR_NAME["Dockerfile-python-wkhtmltopdf"]="PYTHON_BUILD_FULL_IMAGE"
VAR_NAME["Dockerfile-python-playwright"]="PYTHON_WKHTMLTOPDF_IMAGE"
VAR_NAME["Dockerfile-python-chrome"]="PYTHON_PLAYWRIGHT_IMAGE"
VAR_NAME["Dockerfile-python-nodejs"]="PYTHON_CHROME_IMAGE"
VAR_NAME["Dockerfile-python-user"]="PYTHON_NODEJS_IMAGE"
VAR_NAME["Dockerfile-python-app"]="PYTHON_USER_IMAGE"

# 1.3. Descrição resumida para exibir no menu
declare -A DESCR
DESCR["Dockerfile-python-runtime"]="Ambiente Python mínimo: pip, setuptools, wheel, locale pt_BR.UTF-8 e Poetry"
DESCR["Dockerfile-python-build"]="Ferramentas de compilação (build-essential, gfortran, swig, libffi-dev, libssl-dev, qpdf)"
DESCR["Dockerfile-python-build-full"]="Dependências XML/NLP (libxml2-dev, libxslt1-dev, libxmlsec1-dev e NLTK 3.8 com punkt/stopwords)"
DESCR["Dockerfile-python-wkhtmltopdf"]="Instala wkhtmltopdf para conversão HTML → PDF"
DESCR["Dockerfile-python-playwright"]="Instala pacote Python playwright e navegadores (Chromium, Firefox, WebKit)"
DESCR["Dockerfile-python-chrome"]="Instala Google Chrome e ChromeDriver para automação de navegadores"
DESCR["Dockerfile-python-nodejs"]="Instala Node.js (v22) e habilita Yarn via Corepack"
DESCR["Dockerfile-python-user"]="Cria usuário não-root, configura SSH, instala pre-commit"
DESCR["Dockerfile-python-app"]="Copia código da aplicação, instala dependências Python e django-extensions"

# 1.4. Lista ordenada de todos os Dockerfiles válidos
ALL_DOCKERFILES=(
  "Dockerfile-python-runtime"
  "Dockerfile-python-build"
  "Dockerfile-python-build-full"
  "Dockerfile-python-wkhtmltopdf"
  "Dockerfile-python-playwright"
  "Dockerfile-python-chrome"
  "Dockerfile-python-nodejs"
  "Dockerfile-python-user"
  "Dockerfile-python-app"
)

# ---------------------------------------------------------
# 2. Funções auxiliares
# ---------------------------------------------------------

# Exibe menu numerado para seleção de Dockerfiles
function show_menu() {
  echo "Selecione (na ordem desejada) quais Dockerfiles incluir no multi-stage."
  echo "Digite os números entre 2 e 8, separados por espaço.
  Aperte [Enter] para confirmar ambiente de aplicaçaõ python mínimo (opções 1 e 9)."
  echo
  local idx=1
  for df in "${ALL_DOCKERFILES[@]}"; do
    printf "  %2d) %-30s — %s\n" "$idx" "$df" "${DESCR[$df]}"
    ((idx++))
  done
  echo
}

# Converte índice numérico (1..9) em nome do Dockerfile
function idx_to_dockerfile() {
  local i="$1"
  echo "${ALL_DOCKERFILES[$((i - 1))]}"
}

# Verifica se um elemento está presente num array
function contains() {
  local val="$1"; shift
  for e in "$@"; do
    [[ "$e" == "$val" ]] && return 0
  done
  return 1
}

# Processa um único Dockerfile para multi-stage:
#   - Remove apenas o ARG que não é usado em nenhum FROM (ou seja, o ARG de base do estágio atual),
#     mantendo todos os outros ARG (por exemplo, USER_UID, WORK_DIR etc.).
#   - Substitui “FROM ${VAR} AS <stage>” por “FROM <prev_stage> AS <stage>” quando prev_stage estiver definido.
#
# Parâmetros:
#  $1 → nome do Dockerfile (ex: "Dockerfile-python-build")
#  $2 → prev_stage (string vazia se for o primeiro estágio)
#
function process_dockerfile() {
  local filename="$1"
  local prev_stage="$2"
  local var_name="${VAR_NAME[$filename]}"
  local this_stage="${STAGE_NAME[$filename]}"
  local fullpath="$DOCKERFILES_DIR/$filename"

  if [[ ! -f "$fullpath" ]]; then
    echo "Erro: arquivo não encontrado: $fullpath" >&2
    exit 1
  fi

  # Se for o primeiro estágio (prev_stage vazio):
  # - Mantém todos os ARG, pois o ARG de base será usado pela cláusula FROM.
  if [[ -z "$prev_stage" ]]; then
    cat "$fullpath"
    return
  fi

  # Se houver prev_stage definido:
  # - Remove apenas a linha "ARG <var_name>=..." (ARG de base não usado).
  # - Substitui "FROM ${<var_name>} AS <this_stage>" por "FROM <prev_stage> AS <this_stage>".
  awk -v var="$var_name" -v prev="$prev_stage" -v this="$this_stage" '
    BEGIN {
      # Regex exata para "FROM ${VAR} AS this_stage"
      from_re = "^FROM[[:space:]]+\\$\\{" var "\\}[[:space:]]+AS[[:space:]]+" this "$"
      arg_re  = "^ARG[[:space:]]+" var
    }
    {
      # Se a linha for exatamente "ARG <var_name>=..." ou "ARG <var_name>" -> pula
      if ($0 ~ arg_re) next

      # Se a linha bate com FROM ${VAR} AS this_stage, substitui
      if ($0 ~ from_re) {
        print "FROM " prev " AS " this
      } else {
        print
      }
    }
  ' "$fullpath"
}

# ---------------------------------------------------------
# 3. Lógica principal
# ---------------------------------------------------------

echo
echo "=== Montagem interativa de Dockerfile multi-stage ==="
echo

# 3.1. Exibir menu e ler seleção do usuário
show_menu
read -rp "Números correspondentes (separados por espaço) ou tecla \"q\" para ignorar e usar sua própria imagem: " -a escolhas_raw
echo

# Se o primeiro token for "q" ou "Q", sai do script
if [[ ${#escolhas_raw[@]} -eq 1 ]] && [[ "${escolhas_raw[0],,}" == "q" ]]; then
  echo "Saindo…"
  exit 0
fi

# 3.2. Validar índices e montar array final de escolhas
declare -a escolhas=()
dfname="$(idx_to_dockerfile "1")"
escolhas+=($dfname)
for token in "${escolhas_raw[@]}"; do
  [[ -z "$token" ]] && continue
  if ! [[ "$token" =~ ^[2-8]$ ]]; then
    echo "Aviso: '$token' não é número válido (2 a 8). Ignorando."
    continue
  fi
  dfname="$(idx_to_dockerfile "$token")"
  if contains "$dfname" "${escolhas[@]}"; then
    echo "Aviso: '$dfname' já foi selecionado; pulando."
    continue
  fi
  escolhas+=("$dfname")
done
dfname="$(idx_to_dockerfile "9")"
escolhas+=($dfname)

if [[ ${#escolhas[@]} -eq 0 ]]; then
  echo "Nenhuma escolha válida detectada. Abortando."
  exit 1
fi

echo "Você escolheu, na ordem:"
for df in "${escolhas[@]}"; do
  echo "  - $df"
done
echo

# 3.3. Gerar o arquivo Dockerfile.combined
output_file="Dockerfile.combined"
> "$output_file"

prev_stage=""
for df in "${escolhas[@]}"; do
  if [[ -z "$prev_stage" ]]; then
    # Primeiro estágio: mantém todos os ARG, pois o ARG de base será usado no FROM
    process_dockerfile "$df" "" >> "$output_file"
    prev_stage="${STAGE_NAME[$df]}"
  else
    # Estágios subsequentes: remove apenas o ARG de base e ajusta o FROM
    process_dockerfile "$df" "$prev_stage" >> "$output_file"
    prev_stage="${STAGE_NAME[$df]}"
  fi
  echo >> "$output_file"  # linha em branco entre estágios
done

echo "→ Dockerfile combinado gerado em: $output_file"
echo "Todas as declarações ARG de base (não usadas em nenhum FROM) foram removidas."
echo "Para construir a imagem, basta executar:"
echo "  docker build -f $output_file -t minha-imagem-final ."
echo

exit 0

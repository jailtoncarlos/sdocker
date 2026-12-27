#!/bin/bash

git config --global core.autocrlf false
PROJECT_ROOT_DIR=$(pwd -P)

SDOCKER_WORKDIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

function check_and_load_scripts() {
  filename_script="$1"

  RED_COLOR='\033[0;31m'     # Cor vermelha para erros
  NO_COLOR='\033[0m'         # Cor neutra para resetar as cores no terminal

  sdocker_workdir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  scriptsh="$sdocker_workdir/${filename_script}"
  scriptsh=$(echo "$scriptsh" | sed 's/\/\//\//g') # Remove barras duplas

  if [ ! -f "$scriptsh" ]; then
    echo -e "$RED_COLOR DANG: Shell script $scriptsh não existe.\nEsse arquivo possui as funções utilitárias necessárias.\nImpossível continuar!$NO_COLOR"
    exit 1
  else
    source "$scriptsh"
  fi
}

# Carrega o arquivo externo com as funções
check_and_load_scripts "/scripts/utils.sh"
check_and_load_scripts "/scripts/docker_error_handlers.sh"
#check_and_load_scripts "/scripts/create_template_testdb.sh"
check_and_load_scripts "/scripts/read_ini.sh"
check_and_load_scripts "install.sh"

if ! verifica_instalacao; then
    echo_error "Utilitário docker service não instalado!
    Acesse o diretório \"sdocker\" e
    execute o comando ./install.sh"
    exit 1
fi

PROJECT_NAME=$(basename $PROJECT_ROOT_DIR)

DEFAULT_BASE_DIR=$(os_path_join "$PROJECT_ROOT_DIR" "$PROJECT_NAME")
if [ ! -d "$DEFAULT_BASE_DIR" ]; then
  DEFAULT_BASE_DIR="$PROJECT_ROOT_DIR"
fi

INIFILE_PATH="${SDOCKER_WORKDIR}/config.ini"
LOCAL_INIFILE_PATH="${SDOCKER_WORKDIR}/config-local.ini"
if [ ! -f "$LOCAL_INIFILE_PATH" ]; then
  echo ">>> cp ${SDOCKER_WORKDIR}/config-local-sample.ini $LOCAL_INIFILE_PATH"
  cp "${SDOCKER_WORKDIR}/config-local-sample.ini" "$LOCAL_INIFILE_PATH"
fi

PROJECT_DJANGO=$(read_ini "$INIFILE_PATH" "environment_dev_names" "django" | tr -d '\r')
DISABLE_DOCKERFILE_CHECK="false"
DISABLE_DEV_ENV_CHECK="false"

COMMAND_GENERATE_PROJECT="generate-project"
# remove o primeiro argumento que o comando "generate-project"
arg_command=$1
if [ "$PROJECT_ROOT_DIR" = "$SDOCKER_WORKDIR" ] && [ "$arg_command" == "$COMMAND_GENERATE_PROJECT" ]; then
  shift # remove o primeiro argumento
  options=$* # pega todos os argumentos restantes

  # O $options está aspas duplas, ao colocar as aspas, o Bash vai interpretar
  # tudo como um único argumento e não uma lista de argumentos.
  extension_exec_script "$INIFILE_PATH" "$arg_command" $options

elif [ "$PROJECT_ROOT_DIR" = "$SDOCKER_WORKDIR" ]; then
  echo_success "Configurações iniciais do script definidas com sucesso."
  echo_info "Execute o comando \"sdocker\" no diretório raiz do seu projeto.
  ou use o comando \"${COMMAND_GENERATE_PROJECT}\" para gerar um projeto base."
  exit 1
fi
TIPO_PROJECT=${TIPO_PROJECT:-PROJECT_DJANGO}

############## Tratamento env file ##############
DEFAULT_PROJECT_ENV=".env"
DEFAULT_PROJECT_ENV_SAMPLE=".env.sample"

PROJECT_ENV_PATH_FILE=$(get_filename_path "$PROJECT_ROOT_DIR" "$LOCAL_INIFILE_PATH" "envfile" "$PROJECT_NAME")
if [ -z "$PROJECT_ENV_PATH_FILE" ]; then
  PROJECT_ENV_PATH_FILE=$(os_path_join "$PROJECT_ROOT_DIR" "${DEFAULT_PROJECT_ENV}")
fi

PROJECT_ENV_FILE_SAMPLE=$(get_filename_path "$PROJECT_ROOT_DIR" "$LOCAL_INIFILE_PATH" "envfile_sample" "$PROJECT_NAME" )
if [ -z "$PROJECT_ENV_FILE_SAMPLE" ]; then
  PROJECT_ENV_FILE_SAMPLE=$(os_path_join "$PROJECT_ROOT_DIR" "$DEFAULT_PROJECT_ENV")
fi

_project_file=$(read_ini "$LOCAL_INIFILE_PATH" "envfile" "$PROJECT_NAME" | tr -d '\r')
if [ "$(dirname $PROJECT_ENV_FILE_SAMPLE)" != "$(dirname $PROJECT_ENV_PATH_FILE)" ] && [ -z "$PROJECT_ENV_PATH_FILE" ] ; then
  echo_error "O diretório do arquivo ${DEFAULT_PROJECT_ENV} é diferente do arquivo $(basename $PROJECT_ENV_FILE_SAMPLE). Impossível continuar"
  echo_warning "Informe o path do arquivo ${DEFAULT_PROJECT_ENV} nas configurações do \"sdocker\".
  Para isso, adicione a linha <<nome_projeto>>=<<path_arquivo_env_sample>> na seção \"[envfile]\" no arquivo de
  configuração ${LOCAL_INIFILE_PATH}.
  Exemplo: ${PROJECT_NAME}=$(dirname $PROJECT_ENV_FILE_SAMPLE)/${DEFAULT_PROJECT_ENV}"
  exit 1
fi

############## Tratamento Dockerfile ##############
filename_path=$(get_filename_path "$PROJECT_ROOT_DIR" "$INIFILE_PATH" "dockerfile" "$PROJECT_NAME")
DEFAULT_PROJECT_DOCKERFILE=$filename_path

filename_path=$(get_filename_path "$PROJECT_ROOT_DIR" "$INIFILE_PATH" "dockerfile_sample" "$PROJECT_NAME")
DEFAULT_PROJECT_DOCKERFILE_SAMPLE=$filename_path

############## Tratamento docker-compose ##############
filename_path=$(get_filename_path "$PROJECT_ROOT_DIR" "$INIFILE_PATH" "dockercompose" "$PROJECT_NAME")
DEFAULT_PROJECT_DOCKERCOMPOSE=$filename_path

filename_path=$(get_filename_path "$PROJECT_ROOT_DIR" "$INIFILE_PATH" "dockercompose_sample" "$PROJECT_NAME")
DEFAULT_PROJECT_DOCKERCOMPOSE_SAMPLE=$filename_path

##############################################################################
### FUÇÕES UTILITÁRIAS
##############################################################################
function get_server_name() {
  local _input="$1"

  # Verifique se a entrada está vazia
  if [ -z "$_input" ]; then
    return 1
  fi

  _service_name_parse=$(dict_get "$_input" "${DICT_ARG_SERVICE_PARSE[*]}")
  echo "${_service_name_parse:-$_input}"
}

##############################################################################
### GERANDO ARQUIVO ENV SAMPLE PERSONALIZADO
##############################################################################
function verifica_e_configura_env() {
    local project_env_file_sample="$1"
    local default_project_dockerfile="$2"
    local project_name="$3"
    local config_inifile="$4"
    local local_config_inifile="$5"

    # Função para verificar e retornar o caminho correto do arquivo de requirements
    function get_requirements_file() {
        # Verificar se o arquivo requirements.txt existe
#        if [ -f "$(os_path_join "$project_root_dir" "requirements.txt")" ]; then
        if [ -f "$project_root_dir/requirements.txt" ]; then
            echo "requirements.txt"
            return
        fi

        # Verificar se o arquivo requirements/dev.txt existe
        if [ -f "$project_root_dir/requirements/dev.txt" ]; then
            echo "requirements/dev.txt"
            return
        fi

        # Verificar se o arquivo requirements/development.txt existe
        if [ -f "$project_root_dir/requirements/development.txt" ]; then
            echo "requirements/development.txt"
            return
        fi

        # Caso nenhum arquivo seja encontrado, retornar uma string vazia
        echo ""
    }

    # Definir variáveis de ambiente
    local default_requirements_file #SC2155
    project_root_dir="$(pwd -P)"

    local default_base_dir="$project_root_dir/$project_name"
    local settings_local_file_sample="local_settings_sample.py"

    # A estrutura ${VAR/old/new} substitui a primeira ocorrência de old na variável VAR por new
    # Removendo a plavra "_sample". Ex. local_settings_sample.py irá ficar local_settings.py
    local settings_local_file="${settings_local_file_sample/_sample/}"

    local default_requirements_file #SC2155
    default_requirements_file="$(get_requirements_file $project_root_dir)"

    # Verificar se o arquivo de exemplo de ambiente existe
    if [ ! -f "${project_env_file_sample}" ]; then
        echo_error "Arquivo \"${project_env_file_sample:-$DEFAULT_PROJECT_ENV_SAMPLE}\" não encontrado. Impossível continuar!"
        echo_info "Este arquivo é essencial para configurar as variáveis de ambiente para os containers funcionarem.
        Deseja que este script GERE um arquivo de configuração padrão para seu projeto?"
        # -r: Impede o read de interpretar barras invertidas (\) como caracteres
        # de escape, o que garante que a entrada do usuário seja lida exatamente
        # como digitada.
        read -r -p "Pressione 'S' para confirmar ou [ENTER] para ignorar: " resposta
        resposta=$(echo "$resposta" | tr '[:lower:]' '[:upper:]')  # Converter para maiúsculas

        if [ "$resposta" = "S" ]; then
          resultado=$(determinar_docker_ipam_config)
          default_docker_ipam_config_subment=$(echo "$resultado" | cut -d ' ' -f 1)
          default_docker_ipam_config_gateway_ip=$(echo "$resultado" | cut -d ' ' -f 2)

          # Gera default_docker_vpn_ip substituindo o último octeto por .2
          default_docker_vpn_ip="$(echo "$default_docker_ipam_config_gateway_ip" | sed 's/\.[0-9]\+$/\.2/')"


# Criar  arquivo env sample e inserir as variáveis na ordem inversa
cat <<EOF > "$project_env_file_sample"
#  Define o nome base para os containers, volumes, redes e outros recursos
# criados pelo docker-compose. Evita conflitos entre diferentes projetos que
# usam docker-compose no mesmo host.
COMPOSE_PROJECT_NAME=${project_name}

################################################################################
### DEFINIÇÕES PARA RODAR O ${project_name} COM SDOCKER
################################################################################
DATABASE_DUMP_DIR=${project_root_dir}/dump

############# DEFINIÇÕES DE CONFIGURAÇÕES PARA A APLICAÇÃO DJANGO ##############
# Define o diretório de trabalho dentro do container onde a aplicação será
# montada.
WORK_DIR=/opt/app
# Define a porta exposta no host onde a aplicação Django (ou outra) estará
# acessível.
APP_PORT=8000
# Representar o diretório base raiz do projeto
BASE_DIR=${default_base_dir}

# Define o nome do arquivo de dependências Python que deve ser instalado via pip
# dentro do container.
REQUIREMENTS_FILE=${default_requirements_file}

# Caminho para o arquivo modelo de configurações (.sample)
SETTINGS_LOCAL_FILE_SAMPLE=${settings_local_file_sample}
# Caminho para o arquivo real de configurações locais da aplicação
SETTINGS_LOCAL_FILE=${settings_local_file}

# DEFINIÇÕES DE CONFIGURAÇÕES DE ACESSO AO BANCO
DATABASE_NAME=${project_name}
DATABASE_USER=postgres
DATABASE_PASSWORD=postgres
DATABASE_HOST=db
DATABASE_PORT=5432
# Porta do banco de dados PostgreSQL exposta no host. Permite que ferramentas locais
# (como PyCharm Database, DataGrip, etc) acessem o banco rodando no container.
POSTGRES_EXTERNAL_PORT=5432

# Porta configurada para acessar o Redis. Pode ser usada pela aplicação
# para caching, filas, sessões, etc.
REDIS_HOST=redis
REDIS_PORT=6379
REDIS_EXTERNAL_PORT=6379

# Porta configurada para acessar o PgAdmin (interface gráfica para o PostgreSQL) via
# navegador.
PGADMIN_PORT=8001
PGADMIN_EXTERNAL_PORT=8001

# Cria uma rede bridge com sub-rede personalizada e gateway definido manualmente.
# Util para quem usa VPN e precisa saber o ip do gateway
DOCKER_IPAM_CONFIG_GATEWAY_IP=${default_docker_ipam_config_gateway_ip}
DOCKER_IPAM_CONFIG_SUBNET=${default_docker_ipam_config_subment}

# serve para indicar o nome da branch principal do repositório Git (como main
# ou master) e é utilizada em comandos que comparam alterações entre essa branch
# de referência e a branch atual, especialmente durante execuções do pre-commit.
GIT_BRANCH_MAIN=main

########## DEFINIÇÕES PARA USUÁRIOS PERSONALIZADO DENTRO DO CONTAINER ##########
# Criar um usuário personalizado dentro do container Docker referente ao
# container da aplicação (ex. Django). Isso garante que os arquivos criados ou
# modificados dentro do container tenham os mesmos IDs de usuário e grupo do
# sistema host, evitando, portanto, problemas de permissões e propriedade de
# arquivos.
USER_NAME=$(id -un)
USER_UID=$(id -u)
USER_GID=$(id -g)

################### DEFINIÇÕES PARA CONSTRUÇÃO DE CONTAINER  ###################
# Espera o nome da imagem Docker personalizada para desenvolvimento. Essa
# variável normalmente é preenchida dinamicamente durante o processo de build ou
# atribuída manualmente no '.env'. Define a imagem que será usada pelos serviços
# de aplicação no ambiente Docker.
DEV_IMAGE=python-app:latest
# Define a imagem base do Python usada para construir a imagem de
# desenvolvimento (DEV_IMAGE). Fornece o interpretador Python e dependências
# mínimas necessárias para rodar a aplicação. A versão slim-bullseye é otimizada
# para tamanho e performance.
PYTHON_BASE_IMAGE=python:3.12-slim-bullseye

# Definir qual imagem do PostgreSQL será usada
POSTGRES_IMAGE=postgres:16.3

# Especifica o caminho para o arquivo Dockerfile que será usado para construir a
# imagem da aplicação personalizada (DEV_IMAGE).
DOCKERFILE=${default_project_dockerfile}

# Serve para mapear quais arquivos docker-compose estão associados a cada
# serviço gerenciado pelo projeto. Permite que múltiplos arquivos docker-compose
# sejam utilizados de forma modular e organizada, suportando arquiteturas mais
# complexas e ambientes desacoplados.
COMPOSES_FILES="
all:docker-compose.yml
"

############## DEFINIÇÕES DE SINALIZADORES DE CONTROLE DO SDOCKER ##############
# Váriaveis utilizadas como sinalizadores de controle de comportamento do
# ambiente de desenvolvimento e execução
# Indica que o projeto foi revisado manualmente pelo desenvolvedor. Permite
# pular verificações automáticas de consistência ou estrutura dos diretórios e
# arquivos.
REVISADO=false
# Controla se informações adicionais de log devem ser exibidas. Ativa mensagens
#de log mais detalhadas durante a execução dos serviços.
LOGINFO=false
# Desabilita a verificação de variáveis e arquivos esperados no ambiente de
# desenvolvimento. Permite rodar comandos mesmo que arquivos como '.env',
# '.env.local', 'settings_local.py', etc., não estejam presentes ou completos.
DISABLE_DEV_ENV_CHECK=false
# Desativa a validação da existência do Dockerfile ou da configuração correta
# para a build da imagem.  Permite que o script continue mesmo que o Dockerfile
# esteja ausente ou personalizado.
DISABLE_DOCKERFILE_CHECK=false

################ DEFINIÇÕES DE CONFIGURAÇÃO PARA CONTAINER VPN #################
# Variável  utilizada para definir o ip do container VPN
# Também é utilizada para adicionar uma rota no container "DB" para o container
# VPN
DOCKER_VPN_IP=${default_docker_vpn_ip}
# Define o path o diretório onde está o arquivo docker-compose.yaml
DOCKER_VPN_WORKDIR=

#### DEFINIÇÕES PARA FAZER CÓPIA DO DUMP DO BANCO VIA SCP PARA AMBIENTE COM VPN#
# Variáveis necessárias para poder realizar a cópia do dump do banco do host
# remoto para local host. A cópia é realizada pelo comando scp
DBUSER_PEM_PATH=/your_path/dbuser.pem
DOMAIN_NAME_USER=dbuser
DOMAIN_NAME=dns.domain.local
DATABASE_REMOTE_HOST=database_name_remote_host
DATABASE_REMOTE_DUMP_PATH_DIR=/var/opt/backups/database_name_remote_host.tar.gz

###### DEFINIÇÕES DE CONFIGURAÇÕES DE HOSTS E ROTAS PARA AMBIENTE COM VPN ######
# Variáveis usadas para adiciona uma nova entrada no arquivo /etc/hosts no
# container "DB", permitindo que o sistema resolva nomes de dominío para o
# endereço IP especificado.
ETC_HOSTS="
dns1.domain.local:10.10.1.144
dns2.ifrn.local:10.10.1.244
"
# Variável usada na adição de rota estática à tabela de roteamento para permite
# que o container "DB" acesse uma sub-rede específica (definida em $ROUTE_NETWORK)
# via o IP da VPN interna ($DOCKER_VPN_IP)
ROUTE_NETWORK=10.10.0.0/16

### DEFINIÇÕES PARA CONFIGURAÇÕES DE TESTES AUTOMATIZADOS COM BEHAVE E SELENIUM#
BEHAVE_CHROME_WEBDRIVER=/usr/local/bin/chromedriver
BEHAVE_BROWSER=chrome
BEHAVE_CHROME_HEADLESS=true
SELENIUM_GRID_HUB_URL=http://selenium_grid:4444/wd/hub
TEMPLATE_TESTDB=template_testdb

############# DEFINIÇÕES PARA CONFIGURAÇÕES DO UTILITÁRIO SDOCKER ##############
SDOCKER_WORKDIR=$SDOCKER_WORKDIR

SERVICES_COMMANDS="
all:deploy;undeploy;redeploy;status;restart;logs;up;down
web:makemigrations;manage;migrate;shell_plus;debug;build;git;pre-commit;test_behave
db:psql;wait;dump;restore;copy;build;create-role
node:
pgadmin:
redis:
selenium_grid:
"

SERVICES_DEPENDENCIES="
django:node;redis;db
pgadmin:db
"

ARG_SERVICE_PARSE="
web:django
"
EOF
            echo_success "Arquivo $project_env_file_sample criado."
        fi
    fi

    # Verificar novamente se o arquivo de ambiente foi criado
    if [ ! -f "${project_env_file_sample}" ]; then
        echo_error "Arquivo \"${project_env_file_sample:-$DEFAULT_PROJECT_ENV_SAMPLE}\" não encontrado. Impossível continuar!"
        echo_warning "O comando \"sdocker\" deve ser executado no diretório raiz do seu projeto.
        Atualmente, você está no projeto \"${PROJECT_NAME}\"."
        echo_warning "Ter um modelo de um arquivo \"${DEFAULT_PROJECT_ENV}\" faz parte da arquitetura do \"sdocker\".
        Há duas soluções para resolver isso:
        1. Adicionar o arquivo $project_env_file_sample no diretório raiz (${project_root_dir}) do seu projeto.
        2. Informar o path do arquivo nas configurações do \"sdocker\".
        Para isso, adiciones as linhas:
         - <<nome_projeto>>=<<path_arquivo_env_sample>> na seção \"[envfile]\" no arquivo de configuração ${local_config_inifile}.
           Exemplo: ${project_name}=${project_root_dir}/${DEFAULT_PROJECT_ENV}
         - <<nome_projeto>>=<<path_arquivo_env_sample>> na seção \"[envfile_sample]\" no arquivo de configuração ${local_config_inifile}.
           Exemplo: ${project_name}=${project_root_dir}/${DEFAULT_PROJECT_ENV_SAMPLE}
LEMBRE-SE: você deve executar o comando \"sdocker\" no diretório raiz do seu projeto."
        exit 1
    fi
}

if [ "$PROJECT_ROOT_DIR" != "$SDOCKER_WORKDIR" ]; then
  verifica_e_configura_env "$PROJECT_ENV_FILE_SAMPLE" \
      "$DEFAULT_PROJECT_DOCKERFILE" \
      "$PROJECT_NAME" \
      "$INIFILE_PATH" \
      "$LOCAL_INIFILE_PATH"
fi

##############################################################################
### EXPORTANDO VARIÁVEIS DE AMBIENTE DO ARQUIVO ENV
##############################################################################
configura_env() {
  local project_env_file_sample="$1"
  local project_env_path_file="$2"

  # Verifica se o arquivo env NÃO existe e se o env sample EXISTE,
  # se sim, procede com a cópia do arquivo env sample para env
  if [ ! -f "${project_env_path_file}" ] && [ -f "${project_env_file_sample}" ]; then
    echo ">>> cp ${project_env_file_sample}  ${project_env_path_file}"
    cp "${project_env_file_sample}" "${project_env_path_file}"
  fi

  sleep .5

  # Remove comentários e linhas vazias
  clean_env_file=$(grep -v '^\s*#' "${project_env_path_file}" | grep -v '^\s*$')

  # Manter tudo em uma linha e sem aspas extras ao final de variáveis.
  # 1:a; N; $!ba; — Mesma funcionalidade, juntando todas as linhas.
  # 2. s/=\s*"\s*\n\s*/="/g; — Remove a quebra de linha após = e a primeira "
  #     que abre o valor.
  # 3. s/"\s*\n\s*/ /g; — Remove quebras de linha dentro do valor entre aspas,
  #     substituindo-as por espaços.
  # 4. s/\n/ /g — Remove quebras de linha remanescentes.
  # 5. s/="\s*/=/g — Remove qualquer " (aspas e espaços) no início de valores
  #   ou ao final do valor da variável, mantendo o padrão VARIAVEL=valor sem
  #   aspas extras.
  # 6. s/\"$// — Este comando remove uma aspas dupla (") ao final da string,
  #    se houver.

#  clean_env_file=$(echo "$clean_env_file" | sed -E ':a;N;$!ba;s/=\s*"\s*\n\s*/="/g; s/"\s*\n\s*/ /g; s/\n/ /g; s/="\s*/=/g; s/\"$//')

#  echo "$clean_env_file"



  # Processa o arquivo linha por linha, exportando cada variável
  # xargs -0 lê o conteúdo do arquivo ${project_env_path_file} (${DEFAULT_PROJECT_ENV}), assumindo
  # que as variáveis estão no formato VARIAVEL=valor, e tenta exportá-las em
  # uma única linha. O -0 instrui o xargs a processar a entrada de maneira
  # que cada linha de variável seja tratada como uma única entidade
  # 2> /dev/null: Redireciona erros para /dev/null, ignorando mensagens de erro
  # (caso existam variáveis malformadas ou o arquivo esteja vazio).
  export $(echo "${clean_env_file}" | xargs -0) 2> /dev/null

  # Carrega o conteúdo do arquivo env diretamente no script
  # &>/dev/null: Redireciona tanto a saída padrão quanto os erros para /dev/null,
  # suprimindo mensagens de erro e saída do comando.
  source "${project_env_path_file}" #&>/dev/null

  # Imprime as variáveis de ambiente
  # imprime_variaveis_env "${project_env_path_file}"
}


if [ "$PROJECT_ROOT_DIR" != "$SDOCKER_WORKDIR" ]; then
  configura_env "$PROJECT_ENV_FILE_SAMPLE" "$PROJECT_ENV_PATH_FILE"
  _return_func=$?
  if [ "$_return_func" -ne 0 ]; then
    echo_error "Problema relacionado ao conteúdo do arquivo
    ${project_env_path_file:-$DEFAULT_PROJECT_ENV}."
    echo_warning "Certifique-se de que o arquivo
    ${project_env_path_file:-$DEFAULT_PROJECT_ENV}  está formatado corretamente,
    especialmente para variáveis multilinha, que devem ser delimitadas corretamente.
    O uso de aspas (\\\") ou barras invertidas (\\\\) para indicar continuação de
    linha deve ser consistente."
    exit 1
  fi

if ! declare -F determinar_docker_ipam_config >/dev/null 2>&1; then
  # O docker_network_utils.sh já faz 'source utils.sh' internamente
  source "$(dirname "${BASH_SOURCE[0]}")/docker_network_utils.sh"
fi

ensure_docker_ipam_in_env
ensure_vpn_ip_in_env

#check_file_existence "$PROJECT_ENV_PATH_FILE" "yml" "yaml";
#imprime_variaveis_env "${project_env_path_file}"

fi


##############################################################################
### CONVERTENDO ARRAY DO .ENV NA TAD DICT
##############################################################################
# Declarações das variáveis de arrays
DICT_COMPOSES_FILES=()
DICT_SERVICES_COMMANDS=()
DICT_SERVICES_DEPENDENCIES=()
DICT_ARG_SERVICE_PARSE=()

#Conversão das string multilinhas para array
convert_multiline_to_array "$COMPOSES_FILES" DICT_COMPOSES_FILES
convert_multiline_to_array "$SERVICES_COMMANDS" DICT_SERVICES_COMMANDS
convert_multiline_to_array "$SERVICES_DEPENDENCIES" DICT_SERVICES_DEPENDENCIES
convert_multiline_to_array "$ARG_SERVICE_PARSE" DICT_ARG_SERVICE_PARSE

get_dependent_services() {
    local service_name="$1"  # O nome do serviço passado como argumento
    local array_name="$2"    # Nome do array passado como string

    # Inicializa o array como vazio
    eval "$array_name=()"

    # Obtém os serviços que dependem de $service_name e converte a lista para o array
    local dependencies
    dependencies=$(dict_get "$service_name" "${DICT_SERVICES_DEPENDENCIES[*]}")

    # Converte os serviços dependentes para um array
    if [ -n "$dependencies" ]; then
        eval "$array_name=(\$(echo \"$dependencies\" | tr ';' ' '))"
    fi

## Exemplo de uso
#DICT_SERVICES_DEPENDENCIES=("service1:dep1;dep2" "service2:dep3")
#
#declare -a _name_services  # Declara o array onde o resultado será armazenado
#
## Chama a função passando o nome do serviço e o array por referência
#get_dependent_services "service1" _name_services
#
## Exibe o conteúdo do array após a chamada
#echo "Serviços que dependem de service1:"
#for service in "${_name_services[@]}"; do
#    echo "$service"
#done
}

##############################################################################
### DEFINIÇÕES DE VARIÁVEIS GLOBAIS
##############################################################################

LOGINFO="${LOGINFO:-false}"
REVISADO="${REVISADO:-false}"

BEHAVE_CHROME_WEBDRIVER="${BEHAVE_CHROME_WEBDRIVER:-/usr/local/bin/chromedriver}"
BEHAVE_BROWSER="${BEHAVE_BROWSER:-chrome}"
BEHAVE_CHROME_HEADLESS="${BEHAVE_CHROME_HEADLESS:-true}"
SELENIUM_GRID_HUB_URL="${SELENIUM_GRID_HUB_URL:-http://selenium_grid:4444/wd/hub}"
TEMPLATE_TESTDB="${TEMPLATE_TESTDB:-template_testdb}"

COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-$PROJECT_NAME}"
GIT_BRANCH_MAIN=${GIT_BRANCH_MAIN:-master}
REQUIREMENTS_FILE_HELP=""
if [ -f "$REQUIREMENTS_FILE" ]; then
  REQUIREMENTS_FILE_HELP="
          O valor da variável REQUIREMENTS_FILE deve apontar para o diretorio, se existir, e arquivo requiriments.
            Exemplo: REQUIREMENTS_FILE=requiriments/dev.txt
          Se o arquivo requirements.txt estiver na raiz do diretório do projeto, basta informar o nome.
            Exemplo: REQUIREMENTS_FILE=requiriments.txt
  "
fi

REQUIREMENTS_FILE="${REQUIREMENTS_FILE:-requirements.txt}"

# Identifica se o caminho é relativo.
# Se for, adiciona o caminho do projeto
# Remove a primeira ocorrência de / no início da string.
# Se o resultado for igual ao valor original, o caminho é relativo.
if [ "${BASE_DIR#/}" = "$BASE_DIR" ]; then
  dir_path=$(dirname $PROJECT_ROOT_DIR)
  BASE_DIR=$(os_path_join "$dir_path" "$BASE_DIR")
else
  BASE_DIR=${BASE_DIR:-$DEFAULT_BASE_DIR}
fi

SETTINGS_LOCAL_FILE_SAMPLE="${SETTINGS_LOCAL_FILE_SAMPLE:-local_settings_sample.py}"
# A estrutura ${VAR/old/new} substitui a primeira ocorrência de old na variável VAR por new
# Removendo a plavra "_sample". Ex. local_settings_sample.py irá ficar  local_settings.py
DEFAULT_SETTINGS_LOCAL_FILE=${SETTINGS_LOCAL_FILE_SAMPLE/_sample/}
SETTINGS_LOCAL_FILE=${SETTINGS_LOCAL_FILE:-$DEFAULT_SETTINGS_LOCAL_FILE}

DATABASE_NAME=${DATABASE_NAME:-$COMPOSE_PROJECT_NAME}
POSTGRES_USER=${DATABASE_USER:-$POSTGRES_USER}
POSTGRES_PASSWORD=${DATABASE_PASSWORD:-$POSTGRES_PASSWORD}
POSTGRES_DB=${DATABASE_NAME:-$POSTGRES_DB}
POSTGRES_HOST=${DATABASE_HOST:-$POSTGRES_HOST}
POSTGRES_PORT=${DATABASE_PORT:-$POSTGRES_PORT}
POSTGRES_EXTERNAL_PORT=${POSTGRES_EXTERNAL_PORT:-$POSTGRES_PORT}
# postgresql://$POSTGRES_USER:******@$POSTGRES_HOST:$POSTGRES_PORT/$POSTGRES_DB

# Identifica se o caminho é relativo.
# Se for, adiciona o caminho do projeto
# Remove a primeira ocorrência de / no início da string.
# Se o resultado for igual ao valor original, o caminho é relativo.
if [ "${DATABASE_DUMP_DIR#/}" = "$DATABASE_DUMP_DIR" ]; then
  dir_path=$(dirname $PROJECT_ROOT_DIR)
  DATABASE_DUMP_DIR=$(os_path_join "$dir_path" "$DATABASE_DUMP_DIR")
else
  DATABASE_DUMP_DIR="${DATABASE_DUMP_DIR:-$PROJECT_ROOT_DIR/dump}"
fi

POSTGRES_DUMP_DIR=${DATABASE_DUMP_DIR:-dump}
DIR_DUMP=${POSTGRES_DUMP_DIR:-dump}

WORK_DIR="${WORK_DIR:-/opt/app}"
if [ "$PROJECT_ROOT_DIR" != "$SDOCKER_WORKDIR" ] && [ "$DISABLE_DOCKERFILE_CHECK" = "false" ]; then
  if [ -n "$DOCKERFILE" ]; then
    if [ ! -f $DOCKERFILE ]; then
      echo_warning "Variável \"DOCKERFILE\" identificada no arquivo \"$PROJECT_ENV_PATH_FILE\".
      Essa variável especifica o caminho (path) do arquivo Dockerfile. No entando,
      o arquivo especificado \"$DOCKERFILE\" não foi encontrado.

      Para resover isso, edite o arquivo \"$PROJECT_ENV_PATH_FILE\" e procede com
      uma das oppções abaixo:
      1. Incluir o caminho (path) correto do arquivo Dockerfile.
      2. Remover o valor da variável \"DOCKERFILE\" e executar novamente o
      utilitário \"sdocker\". Feito isso, o \"sdocker\" irá gerar um novo arquivo
      Dockerfile para seu projeto.
      3. Se seu projeto não precisa de arquivo \"Dockerfile\", definir a variável
      \"DISABLE_DOCKERFILE_CHECK=true\" no arquivo $PROJECT_ENV_PATH_FILE para e executar novamente
      o \"sdocker\"."
      echo_error "Arquivo \"$DOCKERFILE\" não existe.
      Impossível continuar"
#      read -p "Pressione [ENTER] para sair."
      exit 1
    else
      # arquivo Dockerfile informado no .env
      PROJECT_DOCKERFILE="$DOCKERFILE"
    fi
    else
      PROJECT_DOCKERFILE="$PROJECT_ROOT_DIR/$DEFAULT_PROJECT_DOCKERFILE"
  fi
fi

# Obtendo o nome do Dockerfile sample a partir do diretório de $PROJECT_DOCKERFILE e
# filename de  $PROJECT_DOCKERFILE_SAMPLE

if [ -n "$PROJECT_DOCKERFILE" ]; then
  PROJECT_DOCKERFILE_SAMPLE="$(dirname $PROJECT_DOCKERFILE)/$(basename $DEFAULT_PROJECT_DOCKERFILE_SAMPLE)"
fi

# Tratamento para obter o path do docker-compose
dockercompose=$(dict_get "all" "${DICT_COMPOSES_FILES[*]}")

if [ ! -f "$dockercompose" ]; then
  dirpath="$(dirname $dockercompose)"
  if [ -z "$dirpath" ] || [ "$dirpath" = "." ]; then
    dirpath="$(dirname $PROJECT_ENV_PATH_FILE)"
    dockercompose="${dirpath}/${dockercompose}"
  fi
fi

PROJECT_DOCKERCOMPOSE="${dockercompose:-$DEFAULT_PROJECT_DOCKERCOMPOSE}"
PROJECT_DOCKERCOMPOSE_SAMPLE="$(dirname $PROJECT_DOCKERCOMPOSE)/$(basename $DEFAULT_PROJECT_DOCKERCOMPOSE_SAMPLE)"

PYTHON_BASE_IMAGE="${PYTHON_BASE_IMAGE:-3.12-slim-bullseye}"
#DEV_IMAGE="${DEV_IMAGE:-python-nodejs-base}"
POSTGRES_IMAGE="${POSTGRES_IMAGE:-postgres:16.3}"

APP_PORT=${APP_PORT:-8000}
REDIS_PORT=${REDIS_PORT:-6379}
REDIS_EXTERNAL_PORT=${REDIS_EXTERNAL_PORT:-6379}
PGADMIN_EXTERNAL_PORT=${PGADMIN_EXTERNAL_PORT:-8001}

USER_NAME=${USER_NAME:-$(id -un)}
USER_UID=${USER_UID:-$(id -u)}
USER_GID=${USER_GID:-$(id -g)}

DOCKER_VPN_IP="${DOCKER_VPN_IP:-172.30.0.2}"
DOCKER_IPAM_CONFIG_SUBNET="${DOCKER_IPAM_CONFIG_SUBNET:-172.30.0.0/24}"
DOCKER_IPAM_CONFIG_GATEWAY_IP="${DOCKER_IPAM_CONFIG_GATEWAY_IP:-172.30.0.1}"
ROUTE_NETWORK="${ROUTE_NETWORK:-<<enderero_ip/faixa>> -- Exemplo: 10.10.0.0/16}"

DOMAIN_NAME="${DOMAIN_NAME:-<<url_dns_banco_externo>> -- Exemplo: route.domain.local}"
DATABASE_REMOTE_HOST="${DATABASE_REMOTE_HOST:-<<nome_do_banco_externo>> -- Exemplo: banco_remoto}"

ETC_HOSTS_HELP=""
if [ -z "$ETC_HOSTS" ]; then
          ETC_HOSTS_HELP="
           \"
           <<url_dns_host_banco_externo>>:<<ip_host_banco_externo>>
           <<url_dns_host_externo>>:<<ip_host_externo>>
           ...
           \"
          Exemplo:
            ETC_HOSTS=\"
            route.domain.local:10.10.0.144
            \"
    "
fi

COMMANDS_COMUNS=(up down restart exec run logs shell)

ARG_SERVICE="$1"
ARG_COMMAND="$2"
ARG_OPTIONS="${@:3}"
#SERVICE_NAME=$(get_server_name "${ARG_SERVICE}")
SERVICE_WEB_NAME=$(get_server_name "web")
SERVICE_DEBUG_NAME=$(get_server_name "debug")
SERVICE_DB_NAME=$(get_server_name "db")

DOCKER_IPAM_CONFIG_GATEWAY_IP="${DOCKER_IPAM_CONFIG_GATEWAY_IP:-172.30.0.1}"
DISABLE_DEV_ENV_CHECK="${DISABLE_DEV_ENV_CHECK:-false}"

if [ "$PROJECT_ROOT_DIR" != "$SDOCKER_WORKDIR" ]; then
  if [ "$LOGINFO" = "true" ];  then
    echo_info "PROJECT_ROOT_DIR: $PROJECT_ROOT_DIR"

    result=$(verificar_comando_inicializacao_ambiente_dev "$PROJECT_ROOT_DIR" "$INIFILE_PATH")
    _return_func=$?  # Captura o valor de retorno da função
    read tipo_projeto mensagem <<< "$result"
    if [ "$_return_func" -ne 0 ]; then
      echo_warning "$mensagem"  | fold -s -w 85
    else
      echo_info "Tipo de projeto: $tipo_projeto"
    fi

    if [ "$DISABLE_DEV_ENV_CHECK" = "true" ]; then
      echo_info "Variável \"DISABLE_DEV_ENV_CHECK\"  está  definida  como \"true\" no
      arquivo \"$PROJECT_ENV_PATH_FILE\". A verificação do ambiente de desenvolvimento  foi
      desativada para este projeto."
    fi
    if [ -f "$PROJECT_DOCKERFILE" ];  then
      echo_info "O arquivo Dockerfile '$PROJECT_DOCKERFILE' contém as instruções passo a passo
      para criar a imagem do Docker do seu projeto. Ele define  a imagem base, instala
      as dependências e configura o ambiente de execução."
    else
      echo_warning "Arquivo ${PROJECT_DOCKERFILE:-$DEFAULT_PROJECT_DOCKERFILE} não encontrado. O arquivo Dockerfile é essen-
      cial para a construção da imagem Docker do seu projeto. Sem  ele,
      o Docker não  pode criar a imagem do seu projeto."
    fi

    if [ "$DISABLE_DOCKERFILE_CHECK" = "true" ]; then
      echo_info "Variável \"DISABLE_DOCKERFILE_CHECK\" está  definida  como  \"true\"
      no arquivo \"$PROJECT_ENV_PATH_FILE\". Portanto, o arquivo Dockerfile não será  usado
      para este projeto. "
    fi

    if check_file_existence "$PROJECT_DOCKERFILE_SAMPLE" "yml" "yaml"; then
      echo_info "Arquivo: modelo Dockerfile: $PROJECT_DOCKERFILE_SAMPLE"
    fi
    if check_file_existence "$PROJECT_DOCKERCOMPOSE" "yml" "yaml"; then
      echo_info "O arquivo YAML '$PROJECT_DOCKERCOMPOSE'  define  a  configuração dos
      containers (serviços) Docker. Ele especifica como  os  containers
      serão iniciados, como se comunicarão e quais  recursos  comparti-
      lharão."
    else
      echo_warning "Arquivo ${PROJECT_DOCKERCOMPOSE:-$DEFAULT_PROJECT_DOCKERCOMPOSE} não encontrado. O arquivo
      docker-compose.yml é essencial para a orquestração dos containers Docker
      do seu projeto. Sem ele, o Docker não pode iniciar os containers do seu
      projeto."
    fi
    if [ -f "$PROJECT_DOCKERCOMPOSE_SAMPLE" ]; then
      echo_info "Arquivo modelo docker-compose.yAml sample: $PROJECT_DOCKERCOMPOSE_SAMPLE"
    fi
    if [ -f "$PROJECT_ENV_PATH_FILE" ]; then
      echo_info "Arquivo com definição de variáveis de  ambiente  utilizado  pelo
      docker-compose: $PROJECT_ENV_PATH_FILE"
    else
      echo_warning "Arquivo \"${PROJECT_ENV_PATH_FILE:-$DEFAULT_PROJECT_ENV}\" não
      encontrado. O arquivo ${DEFAULT_PROJECT_ENV} é essencial para a definição das
      variáveis de ambiente usadas pelo docker-compose. Sem ele, o Docker não pode
      iniciar os containers do seu projeto."
    fi
    if [ -f "$PROJECT_ENV_FILE_SAMPLE" ]; then
      echo_info "Arquivo modelo .env: $PROJECT_ENV_FILE_SAMPLE"
    fi
  fi
fi

##############################################################################
### Tratamento para os arquivos docker-compose-base.yml, docker-compose.yml e Dockerfile
##############################################################################
##############################################################################
# Auxiliares (adicione uma vez no arquivo, caso ainda não existam)
##############################################################################
# Preferência por config-local.ini (override) e fallback para config.ini
read_ini_with_local() {
  local base_ini="$1" section="$2" key="$3"
  local local_ini
  local_ini="$(dirname "$base_ini")/config-local.ini"

  local v=""
  if [[ -f "$local_ini" ]]; then
    v="$(read_ini "$local_ini" "$section" "$key" | tr -d '\r')"
  fi
  if [[ -z "$v" || "$v" == "__NONE__" ]]; then
    v="$(read_ini "$base_ini" "$section" "$key" | tr -d '\r')"
  fi
  printf '%s' "$v"
}

# Caminho absoluto a partir de um diretório base
abspath_from() {
  local base_dir="$1" rel="$2"
  realpath -m -- "${base_dir%/}/$rel"
}

##############################################################################
### copy_docker_compose_base (revisado para usar config.ini/config-local.ini)
##############################################################################
copy_docker_compose_base() {
  local config_inifile="$1"
  local docker_compose_path="$2"

  local compose_dir
  compose_dir="$(dirname "$docker_compose_path")"

  # 1) Tenta chave antiga (python_base). Se ausente, usa default/sample
  local dockercompose_base
  dockercompose_base="$(read_ini_with_local "$config_inifile" "dockercompose" "python_base")"

  local project_dockercompose_base_path=""
  local project_dockercompose_base_sample_path=""

  if [[ -n "$dockercompose_base" && "$dockercompose_base" != "__NONE__" ]]; then
    project_dockercompose_base_path="$(abspath_from "$compose_dir" "$dockercompose_base")"
    project_dockercompose_base_sample_path="${project_dockercompose_base_path}.sample"
  else
    # 2) Padrão atual do projeto: [dockercompose].default e [dockercompose_sample].default
    local compose_default compose_default_sample
    compose_default="$(read_ini_with_local "$config_inifile" "dockercompose" "default")"
    compose_default_sample="$(read_ini_with_local "$config_inifile" "dockercompose_sample" "default")"

    # Fallbacks defensivos
    [[ -z "$compose_default" || "$compose_default" == "__NONE__" ]] && compose_default="docker-compose.yml"
    [[ -z "$compose_default_sample" || "$compose_default_sample" == "__NONE__" ]] && compose_default_sample="docker-compose.sample.yml"

    project_dockercompose_base_path="$(abspath_from "$compose_dir" "$compose_default")"
    project_dockercompose_base_sample_path="$(abspath_from "$compose_dir" "$compose_default_sample")"
  fi

  # 3) Copia do .sample se necessário
  if [[ ! -f "$project_dockercompose_base_path" && -f "$project_dockercompose_base_sample_path" ]]; then
    echo ">>> cp $project_dockercompose_base_sample_path $project_dockercompose_base_path"
    cp "$project_dockercompose_base_sample_path" "$project_dockercompose_base_path"
  fi

  # 4) Validação de existência (mensagem corrigida)
  if [[ ! -f "$project_dockercompose_base_path" ]]; then
    echo_warning "Arquivo docker-compose base não encontrado:
    $project_dockercompose_base_path
    Ajustar no INI ([dockercompose].default ou [dockercompose].python_base) ou gerar a partir do sample."
    return 1
  fi

  # 5) Ajustes do serviço db quando o volume :/scripts/ diverge do sdocker/scripts
  local path_volume_script
  path_volume_script="$(grep -oP '(?<=- ).*(?=:/scripts/)' "$project_dockercompose_base_path" | head -n1)"

  local path_sdocker_workdir="${SDOCKER_WORKDIR%/}/scripts/"
  if [[ -n "$path_volume_script" && "$path_volume_script" != "$path_sdocker_workdir" ]]; then
    local dockerfile_postgresql
    dockerfile_postgresql="$(read_ini_with_local "$config_inifile" "dockerfile" "postgresql")"
    local dockerfile_postgresql_path="${SDOCKER_WORKDIR%/}/dockerfiles/${dockerfile_postgresql}"

    # 5.1) Ajuste do dockerfile do db
    local novo_texto
    novo_texto="      dockerfile: ${dockerfile_postgresql_path}"
    sed -i "/$(printf '%s' "$dockerfile_postgresql" | sed 's/[.[\*^$]/\\&/g')/c\\$novo_texto" "$project_dockercompose_base_path"

    # 5.2) Ajuste do volume :/scripts/
    novo_texto="      - ${path_sdocker_workdir}:/scripts/"
    sed -i "/:\/scripts\//c\\$novo_texto" "$project_dockercompose_base_path"

    # 5.3) Ajuste do init do db
    novo_texto="      - ${path_sdocker_workdir}init_database.sh:/docker-entrypoint-initdb.d/init_database.sh"
    sed -i "/docker-entrypoint-initdb.d/c\\$novo_texto" "$project_dockercompose_base_path"
  fi

  return 0
}

##############################################################################
### verifica_e_configura_dockerfile_project (revisada)
##############################################################################
verifica_e_configura_dockerfile_project() {
  local tipo="$1"  # dockerfile | docker-compose
  local env_file_path="$2"
  local docker_file_path="$3"
  local docker_file_or_compose_path="$4"
  local docker_file_or_compose_sample_path="$5"
  local compose_project_name="$6"
  local revisado="$7"
  local dev_image="$8"
  local config_inifile="$9"

  local sdocker_workdir
  sdocker_workdir="$(dirname "$config_inifile")"

  mensagem_explicativa() {
    local tipo="$1"
    if [[ "$tipo" = "dockerfile" ]]; then
      echo_info "Um arquivo \"Dockerfile\" contém instruções para construção de uma imagem Docker.
      O arquivo *.sample é um modelo a ser adaptado ao ambiente."
    else
      echo_info "Um arquivo \"docker-compose.yml\" orquestra múltiplos contêineres Docker.
      O arquivo *.sample fornece uma configuração base a ser personalizada por ambiente."
    fi
  }

  verifica_e_copia_modelo() {
    local tipo="$1" dst="$2" sample="$3" config_inifile="$4" sdocker_workdir="$5"

    if [[ ! -f "$dst" && -f "$sample" ]]; then
      echo_warning "Detectado arquivo de modelo: $sample, porém o arquivo definitivo não existe: $dst."
      mensagem_explicativa "$tipo"
      echo "Deseja copiar o arquivo de modelo?"
      read -r -p "Pressione 'S' para confirmar ou [ENTER] para ignorar: " resposta
      resposta="$(echo "$resposta" | tr '[:lower:]' '[:upper:]')"
      if [[ "$resposta" = "S" ]]; then
        # Quando não for Dockerfile, garantir também o compose base (caso parametrizado)
        if [[ "$tipo" != "dockerfile" ]]; then
          local dockercompose_base
          dockercompose_base="$(read_ini_with_local "$config_inifile" "dockercompose" "python_base")"
          if [[ -n "$dockercompose_base" && "$dockercompose_base" != "__NONE__" ]]; then
            local project_dockercompose_base_path
            project_dockercompose_base_path="$(abspath_from "$(dirname "$dst")" "$dockercompose_base")"
            local sdocker_dockercompose_base_path="${sdocker_workdir%/}/${dockercompose_base}"
            if [[ ! -f "$project_dockercompose_base_path" && -f "$sdocker_dockercompose_base_path" ]]; then
              echo ">>> cp ${sdocker_dockercompose_base_path} ${project_dockercompose_base_path}"
              cp "${sdocker_dockercompose_base_path}" "${project_dockercompose_base_path}"
            fi
          fi
        fi
        echo ">>> cp $sample $dst"
        cp "$sample" "$dst"
        return 0
      fi
      return 1
    fi
    return 0
  }

  gerar_arquivo_modelo() {
    local tipo="$1" dst="$2" sample="$3" dev_image="$4" config_inifile="$5" env_file_path="$6"

    if [[ ! -f "$dst" || -z "$dev_image" ]]; then
      [[ -f "$dst" ]] && echo_info "Arquivo já existe: $dst"
      if [[ ! -f "$sample" ]]; then
        mensagem_explicativa "$tipo"
        echo "Deseja que este script gere um arquivo modelo (${tipo}.sample)?"
        read -r -p "Pressione 'S' para confirmar ou [ENTER] para ignorar: " resposta
        resposta="$(echo "$resposta" | tr '[:lower:]' '[:upper:]')"
        if [[ "$resposta" = "S" ]]; then
          local filename dockerfile_base_dev_sample base_image

          if [[ -z "$dev_image" ]]; then
            base_image="default"
          else
            base_image="${dev_image%%:*}"
            base_image="${base_image//-/_}"
            base_image="$(read_ini_with_local "$config_inifile" "image_base_to_dev" "$base_image")"
            [[ -z "$base_image" || "$base_image" == "__NONE__" ]] && base_image="default"
          fi

          if [[ "$tipo" = "dockerfile" ]]; then
            filename="$(read_ini_with_local "$config_inifile" 'dockerfile' "$base_image")"
            dockerfile_base_dev_sample="${sdocker_workdir%/}/dockerfiles/${filename}"
          else
            filename="$(read_ini_with_local "$config_inifile" 'dockercompose' "$base_image")"
            [[ -z "$filename" || "$filename" == "__NONE__" ]] && filename="$(read_ini_with_local "$config_inifile" 'dockercompose' 'default')"
            dockerfile_base_dev_sample="${sdocker_workdir%/}/${filename}"
          fi

          if [[ -f "$dockerfile_base_dev_sample" ]]; then
            echo ">>> cp ${dockerfile_base_dev_sample} ${sample}"
            cp "${dockerfile_base_dev_sample}" "${sample}"
            echo_success "Arquivo sample criado: ${sample}"
            return 0
          else
            echo_warning "Modelo não localizado: ${dockerfile_base_dev_sample}"
            return 1
          fi
        fi
        return 1
      fi
    fi
    return 0
  }

  verificar_e_atualizar_dev_image() {
    local dev_image="$1" env_file_path="$2" tipo="$3" dst="$4" compose_project_name="$5" LOGINFO="$6"

    if [[ -z "$dev_image" && -f "$docker_file_path" ]]; then
      echo_warning "Variável DEV_IMAGE ausente em '${env_file_path}'. Tentando extrair de '$docker_file_path'..."
      dev_image="$(grep -E "^ARG DEV_IMAGE=" "$docker_file_path" | cut -d '=' -f2 | xargs)"
      [[ -n "$dev_image" ]] && echo_info "Identificado DEV_IMAGE=${dev_image}"
    fi

    if [[ -z "$dev_image" ]]; then
      echo_error "A variável 'DEV_IMAGE' não está definida em '${env_file_path}'."
      echo_info "Defina 'DEV_IMAGE' e execute novamente."
      exit 1
    fi

    [[ "$LOGINFO" = "true" ]] && echo_info "DEV_IMAGE=${dev_image}"

    local env_dev_image
    env_dev_image="$(grep -E "^DEV_IMAGE=" "$env_file_path" | cut -d '=' -f2 | xargs)"

    if [[ "$dev_image" != "$env_dev_image" ]]; then
      echo_warning "Atualizando DEV_IMAGE em '${env_file_path}' para '${dev_image}'."
      sed -i "s|^DEV_IMAGE=.*|DEV_IMAGE=${dev_image}|" "$env_file_path"
    fi

    if [[ "$tipo" = "dockerfile" && -f "$dst" && ! "$(grep -F "${compose_project_name}-dev" "$dst")" ]]; then
      echo_warning "Substituindo 'app-dev' por '${compose_project_name}-dev' em '${dst}'."
      sed -i "s|app-dev|${compose_project_name}-dev|g" "$dst"
    fi
  }

  verificar_existencia_arquivo() {
    local dst="$1" env_file_path="$2" tipo="$3" tipo_nome="$4"
    if [[ ! -f "$dst" ]]; then
      local projeto_dir_path
      projeto_dir_path="$(dirname "$env_file_path")"
      local mensagem_opcao
      if [[ "$tipo" = "dockerfile" ]]; then
        mensagem_opcao="3. Se já existir, definir o path em DOCKERFILE no '${env_file_path}'.
Ex.: DOCKERFILE=${projeto_dir_path}/$(basename "$dst")"
      else
        mensagem_opcao="4. Se já existir, definir o path em COMPOSES_FILES no '${env_file_path}'.
Ex.:
COMPOSES_FILES=\"
all:docker-compose.yml
\""
      fi

      echo_error "Arquivo '${tipo_nome}' não encontrado. Execução interrompida."
      echo_warning "O arquivo '${tipo_nome}' integra a arquitetura do 'sdocker'. Alternativas:
1. Gerar o arquivo '${tipo_nome}' seguindo o assistente do 'sdocker'.
2. Criar manualmente '${dst}' no diretório raiz '${projeto_dir_path}' do projeto.
${mensagem_opcao}
4. Se o projeto não precisa de '${tipo_nome}', defina DISABLE_DOCKERFILE_CHECK=true em '${env_file_path}' e execute novamente."
      exit 1
    fi
  }

  local tipo_nome
  if [[ "$tipo" = "dockerfile" ]]; then
    tipo_nome="Dockerfile"
  else
    tipo_nome="docker-compose.yml"
  fi

  if [[ ! -f "$env_file_path" ]]; then
    echo_error "Arquivo '${env_file_path:-$DEFAULT_PROJECT_ENV}' não encontrado. Execução interrompida."
    exit 1
  fi

  if ! check_file_existence "$docker_file_or_compose_sample_path" "yml" "yaml"; then
    [[ "$LOGINFO" = "true" ]] && echo_warning "Sample ausente: ${docker_file_or_compose_sample_path:-$tipo_nome sample}."
  elif [[ "$revisado" = "true" ]]; then
    echo_warning "Sample encontrado: $docker_file_or_compose_sample_path."
  fi

  if ! check_file_existence "$docker_file_or_compose_path" "yml" "yaml"; then
    echo_warning "Arquivo alvo não encontrado: ${docker_file_or_compose_path:-$tipo_nome}."
  fi

  verifica_e_copia_modelo "$tipo" \
    "$docker_file_or_compose_path" \
    "$docker_file_or_compose_sample_path" \
    "$config_inifile" \
    "$sdocker_workdir"

  gerar_arquivo_modelo "$tipo" \
    "$docker_file_or_compose_path" \
    "$docker_file_or_compose_sample_path" \
    "$dev_image" \
    "$config_inifile" \
    "$env_file_path"

  verifica_e_copia_modelo "$tipo" \
    "$docker_file_or_compose_path" \
    "$docker_file_or_compose_sample_path" \
    "$config_inifile" \
    "$sdocker_workdir"

  verificar_e_atualizar_dev_image "$dev_image" \
    "$env_file_path" \
    "$tipo" \
    "$docker_file_or_compose_path" \
    "$compose_project_name" \
    "$LOGINFO"

  verificar_existencia_arquivo "$docker_file_or_compose_path" \
    "$env_file_path" \
    "$tipo" \
    "$tipo_nome"
}


##############################################################################
### INSERINDO VARIÁVEIS COM VALORES PADRÃO NO INICÍO DO ARQUIVO ENV
###############################################################################
# Só insere caso a variável não exista.

if [ "$PROJECT_ROOT_DIR" != "$SDOCKER_WORKDIR" ] && [ "$TIPO_PROJECT" = "$PROJECT_DJANGO" ]; then
  insert_text_if_not_exists "DATABASE_DUMP_DIR=${DATABASE_DUMP_DIR}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "DATABASE_NAME=${DATABASE_NAME}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "DOCKER_IPAM_CONFIG_SUBNET=${DOCKER_IPAM_CONFIG_SUBNET}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "DOCKER_IPAM_CONFIG_GATEWAY_IP=${DOCKER_IPAM_CONFIG_GATEWAY_IP}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "DOCKER_VPN_IP=${DOCKER_VPN_IP}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "USER_GID=${USER_GID}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "USER_UID=${USER_UID}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "USER_NAME=${USER_NAME}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "PGADMIN_EXTERNAL_PORT=${PGADMIN_EXTERNAL_PORT}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "REDIS_EXTERNAL_PORT=${REDIS_EXTERNAL_PORT}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "APP_PORT=${APP_PORT}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "REQUIREMENTS_FILE=${REQUIREMENTS_FILE}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "DOCKERFILE=${PROJECT_DOCKERFILE}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "POSTGRES_IMAGE=${POSTGRES_IMAGE}" "$PROJECT_ENV_PATH_FILE"
  #insert_text_if_not_exists "BASE_IMAGE=${BASE_IMAGE}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "DEV_IMAGE=${DEV_IMAGE}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "GIT_BRANCH_MAIN=${GIT_BRANCH_MAIN}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "WORK_DIR=${WORK_DIR}" "$PROJECT_ENV_PATH_FILE"
  insert_text_if_not_exists "COMPOSE_PROJECT_NAME=${COMPOSE_PROJECT_NAME}" "$PROJECT_ENV_PATH_FILE"
fi

##############################################################################
### TRATAMENTO DAS VARIÁVEIS DEFINDAS NO ARQUIVO ENV
##############################################################################

#echo "ARG_SERVICE = $ARG_SERVICE"
#echo "ARG_COMMAND = $ARG_COMMAND"
#echo "ARG_OPTIONS = $ARG_OPTIONS"
#echo "SERVICE_NAME = $SERVICE_NAME"
#echo "SERVICE_WEB_NAME = $SERVICE_WEB_NAME"
#echo "SERVICE_DB_NAME = $SERVICE_DB_NAME"
#echo "PROJECT_NAME = $PROJECT_NAME"
#echo "BASE_DIR = $BASE_DIR"
if [ "$PROJECT_ROOT_DIR" != "$SDOCKER_WORKDIR" ] && [ "$REVISADO" = "false" ]; then
  imprime_variaveis_env $PROJECT_ENV_PATH_FILE
  echo_warning "Acima segue TODO os valores das variáveis definidas no arquivo \"${PROJECT_ENV_PATH_FILE}\"."
  read -p "Pressione [ENTER] exibir as principáis variáveis."
  echo "
  Segue abaixo as princípais variáveis:
    * Variável de configuração de caminho de arquivos:
        - BASE_DIR=${BASE_DIR}
        - DATABASE_DUMP_DIR=${DATABASE_DUMP_DIR}
        - REQUIREMENTS_FILE=${REQUIREMENTS_FILE} ${REQUIREMENTS_FILE_HELP}
        - WORK_DIR=${WORK_DIR} -- deve apontar para o diretório dentro do container onde está o código fonte da aplicação.

    * Variável de nomes de arquivos de configuração do Django:
        - SETTINGS_LOCAL_FILE_SAMPLE=${SETTINGS_LOCAL_FILE_SAMPLE}
        - SETTINGS_LOCAL_FILE=${SETTINGS_LOCAL_FILE}

    * Variável de configuração de banco:
        - DATABASE_NAME=${DATABASE_NAME}
        - DATABASE_USER=${DATABASE_USER}
        - DATABASE_PASSWORD=${DATABASE_PASSWORD}
        - DATABASE_HOST=${DATABASE_HOST}
        - DATABASE_PORT=${DATABASE_PORT}

    * Definições de portas para acesso externo ao containers, acesso à máquina host.
        - APP_PORT=${APP_PORT}
        - POSTGRES_EXTERNAL_PORT=${POSTGRES_EXTERNAL_PORT}
        - PGADMIN_EXTERNAL_PORT=${PGADMIN_EXTERNAL_PORT}
        - REDIS_EXTERNAL_PORT=${REDIS_EXTERNAL_PORT}

    * Definições de imagens
       - DEV_IMAGE=${DEV_IMAGE}
       - PYTHON_BASE_IMAGE=${PYTHON_BASE_IMAGE}
       - POSTGRES_IMAGE=${POSTGRES_IMAGE}

    * Configurações para criação de usuário no container web
       Este usuário isola as modificações dentro do container, evitando que alterações nas permissões dos arquivos
       do projeto afetem da máquina local host.
       - USER_NAME=${USER_NAME}
       - USER_UID=${USER_UID}
       - USER_GID=${USER_GID}

    * Configuração da rede interna
      - DOCKER_IPAM_CONFIG_SUBNET=${DOCKER_IPAM_CONFIG_SUBNET}
      - DOCKER_IPAM_CONFIG_GATEWAY_IP=${DOCKER_IPAM_CONFIG_GATEWAY_IP}

    * Demais varíaveis:
       - COMPOSE_PROJECT_NAME=${COMPOSE_PROJECT_NAME}
       - GIT_BRANCH_MAIN=${GIT_BRANCH_MAIN}
       - DOCKERFILE=${PROJECT_DOCKERFILE}

    * Variáveis par definição de acesso via VPN. [OPCIONAIS]
        - VPN_WORK_DIR=${VPN_WORK_DIR}  -- diretório onde estão os arquivos do container VPN
        Variáveis utilizadas para adicionar uma rota no container ${SERVICE_DB_NAME} para o container VPN
          - DOCKER_VPN_IP=${DOCKER_VPN_IP}
          - ROUTE_NETWORK=${ROUTE_NETWORK}
        - DOMAIN_NAME=${DOMAIN_NAME}
        - DATABASE_REMOTE_HOST=${DATABASE_REMOTE_HOST}
        Variáveis usadas para adiciona uma nova entrada no arquivo /etc/hosts no container DB,
        permitindo que o sistema resolva nomes de dominío para o endereço IP especificado.
          - ETC_HOSTS=${ETC_HOSTS} ${ETC_HOSTS_HELP}
  "
  echo_warning "Acima segue as principais variáveis definidas no arquivo \"${PROJECT_ENV_PATH_FILE}\"."
  echo_info "Antes de prosseguir, revise o conteúdo das variáveis apresentadas acima.
  Edite o arquivo \"  $PROJECT_ENV_PATH_FILE
\", copie e cole a definição \"REVISADO=true\" para está mensagem não mais ser exibida."
  read -p "Pressione [ENTER] para continuar."
  echo_info "Execute novamente o \"sdocker ${ARG_SERVICE} $ARG_COMMAND\"."
  exit 1
fi

if [ "$REVISADO" = "true" ] && [ "$LOGINFO" = "true" ]; then
  echo_info "Variável REVISADO=true"
fi

DISABLE_DOCKERFILE_CHECK="${DISABLE_DOCKERFILE_CHECK:-false}"

if [ "$DISABLE_DEV_ENV_CHECK" != "true" ]; then
  result=$(verificar_comando_inicializacao_ambiente_dev "$PROJECT_ROOT_DIR" "$INIFILE_PATH")
  _return_func=$?  # Captura o valor de retorno da função
  read TIPO_PROJECT mensagem <<< "$result"
  if [ $_return_func -eq 1 ]; then
    declare -A environment_conditions
    read_section "$INIFILE_PATH" "environment_dev_existence_condition" environment_conditions
     "${!environment_conditions[*]}"
    echo_error "Ambiente de desenvolvimento não identificado.
    Não conseguiu encontrar os indicadores típicos de um projeto
    ${!environment_conditions[*]}.
    Certifique-se de estar no diretório raiz do seu projeto.
    "
    echo_info "Execute o comando \"sdocker\" no diretório raiz do seu projeto.
    OU para projetos personalizados, defina DISABLE_DEV_ENV_CHECK=true no arquivo
    de configuração $PROJECT_ENV_PATH_FILE e \"sdocker\" execute novamene.
    "
    exit 1
  fi
fi

########################## Validações de variáveis definidas no arquivo .env  ##########################

if [ ! -d "$BASE_DIR" ]; then
  echo_error "Caminho do diretório \"$BASE_DIR\" definido na variável \"BASE_DIR\" no arquivo $PROJECT_ENV_PATH_FILE NÃO existe.
  Edite o arquivo e defina o caminho correto do diretório na variável"
  exit 1
fi

if [ ! -d "$DATABASE_DUMP_DIR" ]; then
  echo_error "Caminho do diretório \"$DATABASE_DUMP_DIR\" definido na variável \"DATABASE_DUMP_DIR\" no arquivo $PROJECT_ENV_PATH_FILE NÃO existe.
  Edite o arquivo e defina o caminho correto do diretório na variável"
  exit 1
fi

if [ "$USER_NAME" != $(id -un) ]; then
  echo_warning "Usuário \"$USER_NAME\" definido na variável \"USER_NAME\" no arquivo $PROJECT_ENV_PATH_FILE
  é diferente do usuário \"$(id -un)\" dos seu sistema operacional \"$(get_os_name)\"."

  echo_info "Deseja que este script faça as devidas correçõe no arquivo \"$PROJECT_ENV_PATH_FILE\" ?"
  read -r -p "Pressione 'S' para confirmar ou [ENTER] para ignorar: " resposta
  resposta=$(echo "$resposta" | tr '[:lower:]' '[:upper:]')  # Converter para maiúsculas
  if [ "$resposta" = "S" ]; then
    # Substitui os valores das variáveis com os novos valores dinâmicos
    sed -i "s/^USER_NAME=.*/USER_NAME=$(id -un)/" "$PROJECT_ENV_PATH_FILE"
    sed -i "s/^USER_UID=.*/USER_UID=$(id -u)/" "$PROJECT_ENV_PATH_FILE"
    sed -i "s/^USER_GID=.*/USER_GID=$(id -g)/" "$PROJECT_ENV_PATH_FILE"
    echo_success "Correções realizadas com suceso."
    read -p "Pressione [ENTER] para continuar."
  fi
fi

############ Tratamento para recuperar os arquivos docker-compose ############
# Função para obter o caminho do arquivo docker-compose
function obter_caminho_dockercompose_base() {
  local project_env_path_file="$1"
  local project_root_dir="$2"
  local config_inifile="$3"

  local project_env_dir="$(dirname $project_env_path_file)"

  # Lê o valor de "dockercompose" no arquivo de configuração INI para definir o arquivo base do Docker Compose
  local dockercompose_base
  dockercompose_base=$(read_ini "$config_inifile" "dockercompose" "python_base" | tr -d '\r')

  # Define o caminho inicial para buscar o arquivo compose no diretório do ambiente
  local compose_filepath="${project_env_dir}/${dockercompose_base}"

  # Verifica se o arquivo existe no diretório do ambiente; se não, verifica no diretório de desenvolvimento
  if [ ! -f "$compose_filepath" ]; then
    compose_filepath="${project_root_dir}/${dockercompose_base}"

    # Se o arquivo não existir em nenhum dos diretórios, define compose_filepath como vazio
    if [ ! -f "$compose_filepath" ]; then
      compose_filepath=""
    fi
  fi

  # Se compose_filepath não estiver vazio, formata o caminho para uso com a flag "-f"
  if [ -n "$compose_filepath" ]; then
    echo "$compose_filepath"
    return 0
  fi

  return 1  # Retorna 1 se não encontrar o caminho do Docker Compose

# Exemplo de uso da função:
# caminho_compose=$(obter_caminho_compose "/caminho/para/config.ini" "/caminho/para/env" "/caminho/para/dev")
# if [ $? -eq 0 ]; then
#   echo "Caminho encontrado: $caminho_compose"
# else
#   echo "Caminho do Docker Compose não encontrado."
# fi
}

function get_compose_command() {
  local project_env_path_file="$1"
  local project_root_dir="$2"
  local dict_services_commands="$3"
  local dict_composes_files="$4"
  local config_inifile="$5"

  local dockercompose_base
  local composes_files=()
  local compose_filepath
  local dir_path

  local services=($(dict_keys "${dict_services_commands[*]}"))
  local project_env_dir="$(dirname $project_env_path_file)"

  if [ ! -f "$project_env_path_file" ]; then
    echo_error "Arquivo \"${project_env_path_file:-$DEFAULT_PROJECT_ENV}\" não encontrado. Impossível continuar!"
    exit 1
  fi

  local file
  for service in ${services[*]}; do
    file=$(dict_get "$service" "${dict_composes_files[*]}")
    if [ ! -z "$file" ]; then
      compose_filepath="$file"
      dir_path="$(dirname $compose_filepath)"
      if [ "$dir_path" = "." ]; then
        compose_filepath=$project_env_dir/$file
      fi

      if ! check_file_existence "$compose_filepath" "yml" "yaml"; then
        echo_error "Arquivo ${compose_filepath:$DEFAULT_PROJECT_DOCKERCOMPOSE} não encontrado. Impossível continuar!"
        exit 1
      fi

      composes_files+=("-f $compose_filepath")
    fi
  done

  compose_filepath=$(obter_caminho_dockercompose_base "$project_env_dir" \
    "$project_root_dir" \
    "$config_inifile")

  if [ -f "$compose_filepath" ]; then
    compose_filepath="-f ${compose_filepath}"
  fi

  # Retornar o valor de COMPOSE
  COMPOSE="docker compose ${compose_filepath} ${composes_files[*]}"
  echo "$COMPOSE"
  return 0
}

if [ "$PROJECT_ROOT_DIR" != "$SDOCKER_WORKDIR" ]; then
  COMPOSE=$(get_compose_command "$PROJECT_ENV_PATH_FILE" \
      "$PROJECT_ROOT_DIR" \
      "${DICT_SERVICES_COMMANDS[*]}" \
      "${DICT_COMPOSES_FILES[*]}" \
      "$INIFILE_PATH")

  _return_func=$?
  if [ $_return_func -eq 1 ]; then
    echo_error "$COMPOSE"
    exit 1
  fi
fi

########################## Validações das variávies para projetos DJANGO ##########################
sair=0
if [ "$PROJECT_ROOT_DIR" != "$SDOCKER_WORKDIR" ] && [ "$TIPO_PROJECT" = "$PROJECT_DJANGO" ]; then

  # Verificar se a variável COMPOSE_PROJECT_NAME está definida
  if [ -z "${COMPOSE_PROJECT_NAME}" ]; then
      echo_error "A variável COMPOSE_PROJECT_NAME não está definida no arquivo \"${PROJECT_ENV_PATH_FILE}\""
      echo_info "Essa variável é usada pelo Docker Compose para definir o nome do projeto.
      O nome do projeto serve como um \"prefixo\" comum para os recursos criados por aquele projeto,
      como redes, volumes, containers e outros objetos Docker."
      echo_info "Sugestão de nome \"COMPOSE_PROJECT_NAME=PROJECT_NAME\". Copie e cole essa definição no arquivo \"${PROJECT_ENV_PATH_FILE}\""
      sair=1
  fi

  if [ ! -d "$BASE_DIR" ]; then
    echo_error "Diretório base do projeto $BASE_DIR não existe.!"
    echo_info "Defina o nome dele na variável \"BASE_DIR\" em \"${PROJECT_ENV_PATH_FILE}\""
    sair=1
  fi

  file_requirements_txt="${PROJECT_ROOT_DIR}/${REQUIREMENTS_FILE}"

  if [ ! -f "$file_requirements_txt" ]; then
    echo ""
    echo_error "Arquivo $file_requirements_txt não existe.!"
    echo_info "Esse arquivo possui as bibliotecas necessárias para a aplicação funcionar."
    echo_info "Defina o nome dele na variável \"REQUIREMENTS_FILE\" em \"${PROJECT_ENV_PATH_FILE}\""
    sair=1
  fi

  settings_local_file_sample=$SETTINGS_LOCAL_FILE_SAMPLE
  settings_local_file="${SETTINGS_LOCAL_FILE:-local_settings.py}"

  # Verifica se o arquivo local settings NÃO existe E se settings sample existe, confirmando,
  # copiara o arquivo settings sample para local settings confome nomes definidos
  # nas variáveis de ambiente acima
  if [ ! -f "$BASE_DIR/$settings_local_file" ] && [ -f "$BASE_DIR/$settings_local_file_sample" ]; then
    echo ">>> cp $BASE_DIR/$settings_local_file_sample $BASE_DIR/$settings_local_file"
    cp "$BASE_DIR/$settings_local_file_sample" "$BASE_DIR/$settings_local_file"
    sleep 0.5
  fi
  if [ ! -f "$BASE_DIR/$settings_local_file_sample" ]; then
    echo ""
    echo_error "Arquivo settings sample ($BASE_DIR/$settings_local_file_sample) não existe.!"
    echo_info "Esse arquivo é o modelo de configurações mínimas necessárias para a aplicação funcionar."
    echo_info "Defina o nome dele na variável \"SETTINGS_LOCAL_FILE_SAMPLE\" em \"${PROJECT_ENV_PATH_FILE}\""
    sair=1
  fi
  if [ ! -f "$BASE_DIR/$settings_local_file" ]; then
    echo ""
    echo_error "Arquivo $BASE_DIR/$settings_local_file não existe.!"
    echo_info "Esse arquivo possui as configurações mínimas necessárias para a aplicação funcionar."
    echo_info "Defina o nome dele na variável \"SETTINGS_LOCAL_FILE\" em \"${PROJECT_ENV_PATH_FILE}\""
    sair=1
  fi

  if [ $sair -eq 1 ]; then
    # Verifica se a variável existe no arquivo e possui valor
    if ! grep -q "^SETTINGS_LOCAL_FILE_SAMPLE=.*[^[:space:]]$" "$PROJECT_ENV_PATH_FILE"; then
      sair=1
      echo "Váriável \"SETTINGS_LOCAL_FILE_SAMPLE\" está vazia.
      Essa variável define o nome do arquivo modelo de configuração (settings) local.
      Em alguns projeto, o nome desse arquivo é \"local_settings_sample.py\".
      Edite o arquivo \"${PROJECT_ENV_PATH_FILE}\" e defina o valor para essa variável."
    fi
   # Verifica se a variável existe no arquivo e possui valor
    if ! grep -q "^SETTINGS_LOCAL_FILE=.*[^[:space:]]$" "$PROJECT_ENV_PATH_FILE"; then
      sair=1
      echo "Váriável \"SETTINGS_LOCAL_FILE\" está vazia.
      Essa variável define o nome do arquivo modelo de configuração (settings) local.
      Em alguns projeto, o nome desse arquivo é \"local_settings_sample.py\".
      Edite o arquivo \"${PROJECT_ENV_PATH_FILE}\" e defina o valor para essa variável."
    fi

    echo ""
    echo_error "Impossível continuar!"
    echo_error "Corriga os problemas relatados acima e então execute o comando novamente."
    exit $sair
  fi

  if [ ! -f "$SDOCKER_WORKDIR/scripts/init_database.sh" ]; then
    echo_warning "Arquivo $SDOCKER_WORKDIR/scripts/init_database.sh não existe. Sem ele, torna-se impossível realizar dump ou restore do banco.!"
    read -p "Pressione [ENTER] para continuar."
  fi

  PRE_COMMIT_CONFIG_FILE="${PRE_COMMIT_CONFIG_FILE:-.pre-commit-config.yaml}"
  file_precommit_config="${PROJECT_ROOT_DIR}/${PRE_COMMIT_CONFIG_FILE}"
  if [ ! -f "$file_precommit_config" ]; then
    echo ""
    echo_error "Arquivo $file_precommit_config não existe!"
    echo_info "O arquivo .pre-commit-config.yaml é a configuração central para o pre-commit, onde você define quais
    hooks serão executados antes dos commits no Git. Ele automatiza verificações e formatações, garantindo que o código
    esteja em conformidade com as regras definidas, melhorando a qualidade e consistência do projeto.

    Deseja que este script copie um arquivo pré-configurado para seu projeto?"
    read -r -p "Pressione 'S' para confirmar ou [ENTER] para ignorar: " resposta
    resposta=$(echo "$resposta" | tr '[:lower:]' '[:upper:]')  # Converter para maiúsculas
    if [ "$resposta" = "S" ]; then
      echo ">>> cp ${SDOCKER_WORKDIR}/${PRE_COMMIT_CONFIG_FILE} $file_precommit_config"
      cp "${SDOCKER_WORKDIR}/${PRE_COMMIT_CONFIG_FILE}" "$file_precommit_config"
      sleep 0.5

      if [ ! -d "${PROJECT_ROOT_DIR}/pre-commit-bin" ]; then
        echo ">>> mkdir -p ${PROJECT_ROOT_DIR}/pre-commit-bin"
        mkdir -p "${PROJECT_ROOT_DIR}/pre-commit-bin"
      fi
      sleep 0.5

      echo ">>> cp -r ${SDOCKER_WORKDIR}/pre-commit-bin ${PROJECT_ROOT_DIR}/pre-commit-bin"
      cp -r "${SDOCKER_WORKDIR}/pre-commit-bin" "${PROJECT_ROOT_DIR}"
      sleep 0.5
    fi
  fi
fi

##############################################################################
### Outras validações
##############################################################################
CHECK_FOR_UPDATES_DAYS="${CHECK_FOR_UPDATES_DAYS:-7}"
if [ "$LOGINFO" = "true" ]; then
  echo_info "Verificação de atualização definido para $CHECK_FOR_UPDATES_DAYS dias. Caso  deseje al-
  terar, defina a variável CHECK_FOR_UPDATES_DAYS no arquivo  de  confi-
  guração $PROJECT_ENV_PATH_FILE"
fi
repo_url=$(read_ini "$INIFILE_PATH" "repository" "clone" | tr -d '\r')
verificar_e_atualizacao_repositorio "$SDOCKER_WORKDIR" "$repo_url" "$CHECK_FOR_UPDATES_DAYS"

##############################################################################
### Funções utilitárias para instanciar os serviços
##############################################################################

get_service_names() {
  # Função que retorna um array de nomes de serviços (excluindo "all")
  local _services=($(dict_keys "${DICT_SERVICES_COMMANDS[*]}"))
  local result=()

  local _name_service
  local _service_name_parse
  for (( idx=${#_services[@]}-1 ; idx>=0 ; idx-- )); do
    _name_service=${_services[$idx]}
    _service_name_parse=$(dict_get $_name_service "${DICT_ARG_SERVICE_PARSE[*]}")

    for _parsed_service in ${_service_name_parse[*]}; do
      _name_service=$_parsed_service
    done

    # Adicionar ao array apenas se o nome do serviço não for "all"
    if [ "$_name_service" != "all" ]; then
      result+=("$_name_service")
    fi
  done

  echo "${result[@]}"  # Retorna o array de nomes
}

# Função para verificar a validade do comando
function check_command_validity() {
  local command="$1"
  local available_commands=("$2")
  local all_commands_local=("$3")
  local arg_count="$4"
  local message="$5"

  # Nomes das variáveis de erro passadas como strings
  local error_danger_message_name="$6"
  local error_warning_message_name="$7"

  local service_name="$8"

  # Inicializar mensagens de erro como vazias
  eval "$error_danger_message_name=''"
  eval "$error_warning_message_name=''"

  if ! in_array "$command" "${available_commands[*]}" && ! in_array "$command" "${all_commands_local[*]}"; then
    local danger_message="${message} [${command}] não existe."
    if [ -n "$service_name" ]; then
      danger_message="${message} [${command}] não existe para o serviço [${service_name}]."
    fi

    local warning_message="${message}s disponíveis: ${available_commands[*]}"

    if [ -n "$all_commands_local" ]; then
      warning_message="${message}s disponíveis: \n\t\tcomuns: ${all_commands_local[*]} \n\t\tespecíficos: ${available_commands[*]}"
    fi

    # Atualizar mensagens de erro usando eval
    eval "$error_danger_message_name=\"\$danger_message\""
    eval "$error_warning_message_name=\"\$warning_message\""

    return 1 # Falha - comando não existe
  else
    return 0 # Sucesso - comando existe
  fi
  return 0
}


# Função para verificar e validar argumentos
function verify_arguments() {
  # Copia os argumentos para variáveis locais
  local arg_service_name="$1"
  local arg_command="$2"
  local services_local=("$3")
  local specific_commands_local=("$4")
  local all_commands_local=("$5")
  local arg_count="$6"

  # Nomes das variáveis de erro passadas como strings
  local error_message_danger_name="$7"
  local error_message_warning_name="$8"

  # Inicializa as mensagens de erro como vazias
  eval "$error_message_danger_name=''"
  eval "$error_message_warning_name=''"

  local empty_array=()

  if [ "$arg_count" -eq 0 ]; then
    eval "$error_message_danger_name='Argumento [NOME_SERVICO] não informado.'"
    eval "$error_message_warning_name='Serviços disponíveis: ${services_local[*]}'"
    return 1 # falha
  fi

  # Verifica se o serviço existe
  check_command_validity "$arg_service_name" "${services_local[*]}" "${empty_array[*]}" "$arg_count" "Serviço" \
    "$error_message_danger_name" "$error_message_warning_name"
  local _service_ok=$?
  if [ "$_service_ok" -eq 1 ]; then
    return 1 # falha
  fi

  if [ "$arg_count" -eq 1 ]; then
    if [ "$_service_ok" -eq 0 ]; then # serviço existe
      eval "$error_message_danger_name='Argumento [COMANDOS] não informado.'"
      eval "$error_message_warning_name='Service $arg_service_name
          Comandos disponíveis:
              Comuns: ${all_commands_local[*]}
              Específicos: ${specific_commands_local[*]}'"
    fi
    return 1 # falha
  fi

  # Verifica se o comando para o serviço existe.
  check_command_validity "$arg_command" "${specific_commands_local[*]}" "${all_commands_local[*]}" "$arg_count" "Comando" \
    "$error_message_danger_name" "$error_message_warning_name" "$arg_service_name"
  local _command_ok=$?
  if [ "$_command_ok" -eq 1 ]; then
    return 1 # falha
  fi
  return 0 # sucesso

## Variáveis para mensagens de erro
#error_message_danger=""
#error_message_warning=""
#
## Listas de serviços e comandos
#services=("service1" "service2")
#specific_commands=("start" "stop")
#all_commands=("status" "reload")
#
## Chamada da função
#verify_arguments "service1" "start" services[@] specific_commands[@] all_commands[@] 2 \
#    error_message_danger error_message_warning
#result=$?
#
#if [ $result -eq 0 ]; then
#    echo "Verificação bem-sucedida."
#else
#    echo "Erro grave: $error_message_danger"
#    echo "Aviso: $error_message_warning"
#fi

}

function imprimir_orientacao_uso() {
  local __usage="
  Usar: $CURRENT_FILE_NAME [NOME_SERVICO] [COMANDOS] [OPCOES]
  Nome do serviço:
    all                         Representa todos os serviços
    web                         Serviço rodando a aplicação WEB
    db                          Serviço rodando o banco PostgreSQL
    pgadmin                     [Só é iniciado sob demanda]. Deve ser iniciado após o *db* , usar o endereço http://localhost:${PGADMIN_EXTERNAL_PORT} , usuário **admin@pgadmin.org** , senha **admin** .
    redis                       Serviço rodando o cache Redis
    celery                      [Só é iniciado sob demanda]. Serviço rodando a aplicacão SUAP ativando a fila de tarefa assíncrona gerenciada pelo Celery

  Comandos:

    Comando comuns: Comandos comuns a todos os serciços, exceto **all**
      up                        Sobe o serviço [NOME_SERVICO] em **foreground**
      down                      Para o serviço [NOME_SERVICO]
      restart                   Para e reinicar o serviço [NOME_SERVICO] em **background**
      exec                      Executar um comando usando o serviço [NOME_SERVICO] já subido antes, caso não tenha um container em execução, o comando é executado em em um novo container
      run                       Executa um comando usando a imagem do serviço [NOME_SERVICO] em um **novo** serviço
      logs                      Exibe o log do serviço [NOME_SERVICO]
      shell                     Inicia o shell (bash) do serviço [NOME_SERVICO]

    Comandos específicos:

      all:
        deploy                  Implanta os serviços, deve ser executado no primeiro uso, logo após o
        undeploy                Para tudo e apaga o banco, útil para quando você quer fazer um reset no ambiente
        redeploy                Faz um **undeploy** e um **deploy**
        status                  Lista o status dos serviços
        restart                 Reinicia todos os serviços em ****background***
        logs                    Mostra o log de todos os serviços
        up                      Sobe todos os serviços em **foreground**
        down                    Para todos os serviços

      web:
        build                Constrói a imagem da aplicação web
        makemigrations       Executa o **manage.py makemigrations**
        manage               Executa o **manage.py**
        migrate              Executa o **manage.py migrate**
        shell_plus           Executa o **manage.py shell_plus**
        debug                Inicia um serviço com a capacidade de usar o **breakpoint()** para **debug**

      db:
        psql                 Executa o comando **psql** no serviço
        wait                 Prende o console até que o banco suba, útil para evitar executar **migrate** antes que o banco tenha subido completamente
        dump               Realiza o dump do banco no arquivo $DIR_DUMP/$POSTGRES_DB.sql.gz
        restore              Restaura o banco do arquivo *.sql ou *.gz que esteja no diretório $DIR_DUMP

  Opções: faz uso das opções disponíveis para cada [COMANDOS]

  ˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆˆ
  "
  echo_info "$__usage"
}

# Função para imprimir erros
function print_error_messages() {
  local error_danger_message=$1
  local error_info_message=$2

  if [ ! -z "$error_info_message" ]; then
    imprimir_orientacao_uso
    echo_error "$error_danger_message"
    echo_warning "$error_info_message

    Usar: $CURRENT_FILE_NAME [NOME_SERVICO] [COMANDOS] [OPCOES]
    Role para cima para demais detalhes dos argumentos [NOME_SERVICO] [COMANDOS] [OPCOES]
    "
    exit 1
  fi
}

# Função para processar o comando com base no serviço e argumentos
function process_command() {
  local arg_count=$1
  local service_exists=$2
  _service_name=$(get_server_name "${ARG_SERVICE}")

  if [ "$ARG_COMMAND" = "up" ]; then
    service_up "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "down" ]; then
    service_down "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "restart" ]; then
    service_restart "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "exec" ]; then
    service_exec "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "run" ]; then
    service_run "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "logs" ]; then
    service_logs "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "shell" ]; then
    service_shell "${_service_name}" "$ARG_OPTIONS"

  #for all containers
  elif [ "$ARG_COMMAND" = "status" ]; then
    service_status "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "undeploy" ]; then
    service_undeploy "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "deploy" ]; then
    service_deploy "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "redeploy" ]; then
    service_redeploy "${_service_name}" "$ARG_OPTIONS"

  #for db containers
  elif [ "$ARG_COMMAND" = "psql" ]; then
    command_db_psql "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "restore" ]; then
    database_db_restore "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "dump" ]; then
    database_db_dump "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "copy" ]; then
    database_db_scp "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "create-role" ]; then
    # Removido aspas duplas de 'ARG_OPTIONS' para permitir passagem de
    # argumentos com espaços
    database_create_role "${_service_name}" $ARG_OPTIONS

  #for web containers
  elif [ "$ARG_COMMAND" = "build" ]; then
    service_build "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "manage" ]; then
    command_web_django_manage "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "makemigrations" ]; then
    command_web_django_manage "${_service_name}" makemigrations "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "migrate" ]; then
    command_web_django_manage  "${_service_name}" "migrate" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "shell_plus" ]; then
    command_web_django_manage "${_service_name}" "shell_plus" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "test_behave" ]; then
    command_web_test_behave  "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "debug" ]; then
    command_web_django_debug "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "pre-commit" ]; then
    command_pre_commit "${_service_name}" "$ARG_OPTIONS"
  elif [ "$ARG_COMMAND" = "git" ]; then
    command_git "${_service_name}" "$ARG_OPTIONS"
  else
    echo_warning "Comando \"$ARG_COMMAND\" sem função associada."

    # Busca os scripts associados aos comandos disponíveis em uma seção
    # específica do arquivo de configuração LOCAL_INIFILE_PATH, normaliza os caminhos
    # e executa cada script, passando como argumentos o comando ajustado
    # (arg_command) e qualquer opção adicional fornecida. Essa estrutura é útil
    # para executar dinamicamente scripts baseados em configurações externas e
    # é comumente usada para sistemas de plugins ou extensões.
    # Exemplo de definição no arquivo config-local.ini:
    # [extensions]
    # maven-tomcat=docker-java-base-web-app/maven_project.sh

    # Declara o array available_commands e popula com comandos da seção
    # "extensions" no LOCAL_INIFILE_PATH
    declare -a available_commands
    list_keys_in_section "$LOCAL_INIFILE_PATH" "extensions" available_commands

    local has_exec="false"
    # Executa o loop somente se available_commands contiver algum comando
    if [ ${#available_commands[@]} -gt 0 ]; then
      for command in "${available_commands[@]}"; do
        if [ "$ARG_COMMAND" = "$command" ]; then
          extension_exec_script "$LOCAL_INIFILE_PATH" \
            "$_service_name" \
            "$ARG_COMMAND" \
            $ARG_OPTIONS
          has_exec="true"
        fi
      done
    fi

    # Caso o comando $ARG_COMMAND não possua função associada ou não tenha sido
    # mapeado no $LOCAL_INIFILE_PATH, exuta executa service_exec com os
    # parâmetros fornecidos
    if [ "$has_exec" = "false" ]; then
      if check_service_in_docker_compose "$PROJECT_DOCKERCOMPOSE" "$_service_name"; then
        service_exec "${_service_name}" "$ARG_COMMAND" "$ARG_OPTIONS"
      elif [ -z "$ARG_OPTIONS" ]; then
        echo_warning "Argumento não informado para o comando \"$ARG_COMMAND\"."
        echo_info "Executando comando $ARG_COMMAND com docker..."
        echo ">>> docker $ARG_COMMAND --help"
        docker "$ARG_COMMAND" --help
      else
        echo_info "Executando comando $ARG_COMMAND com docker..."
        echo ">>> docker $ARG_COMMAND $ARG_OPTIONS"
        docker "$ARG_COMMAND" $ARG_OPTIONS
      fi
    fi
  fi
}

##############################################################################
### FUNÇÕES RESPONSÁVEIS POR INSTACIAR OS SERVIÇOS
##############################################################################
function docker_build() {
  local dockerfile_path="$1"
  local image_name="$2"
  local work_dir="$3"
  local requirements_file="$4"
  local user_name="$5"
  local user_uid="$6"
  local user_gid="$7"
  local force="$8"

  if [ "$force" = "true" ] || ! verifica_imagem_docker "$image" "latest" ; then
    echo ">>>
    docker build
      --build-arg WORK_DIR=$work_dir
      --build-arg REQUIREMENTS_FILE=$requirements_file
      --build-arg USER_UID=$user_uid
      --build-arg USER_GID=$user_gid
      --build-arg USER_NAME=$user_name
      -t $image_name
      -f $dockerfile_path .
    "
    docker build \
      --build-arg WORK_DIR="$work_dir" \
      --build-arg REQUIREMENTS_FILE="$requirements_file" \
      --build-arg USER_UID="$user_uid" \
      --build-arg USER_GID="$user_gid" \
      --build-arg USER_NAME="$user_name" \
      -t "$image_name" \
      -f "$dockerfile_path" .

    _return_command=$?
    if [ "$_return_command" -ne 0 ]; then
      echo_error "Falha a compilar a imagem \"$image\", veja o erro acima."
      exit 1
    fi
  elif verifica_imagem_docker "$image" "latest"; then
      echo_warning "A imagem ${image}:latest já existe localmente.
      Caso queria reconstruí-la novamente, use a opção \"--force\"."
  fi
}

function build_python_base() {
  local force="$1"
  echo ">>> ${FUNCNAME[0]} $force"

  chave_ini="python_base"
  dockerfile=$(get_filename_path "$SDOCKER_WORKDIR" "$INIFILE_PATH" "dockerfile" "$chave_ini")
  dockerfile_path="${SDOCKER_WORKDIR}/dockerfiles/${dockerfile}"
  image_name="${chave_ini//_/-}"  # Substitui "_" por "-"

  docker_build "$dockerfile_path" \
    "$image_name" \
    "" \
    "" \
    "" \
    "" \
    "" \
    $force
}

function build_python_user() {
  local force="$1"
  echo ">>> ${FUNCNAME[0]} $force"

  chave_ini="python_base"
  dockerfile=$(get_filename_path "$SDOCKER_WORKDIR" "$INIFILE_PATH" "dockerfile" "$chave_ini")
  dockerfile_path="${SDOCKER_WORKDIR}/dockerfiles/${dockerfile}"
  image_name="${chave_ini//_/-}"  # Substitui "_" por "-"

  docker_build "$dockerfile_path" \
  "$image_nameimage_name" \
  "$WORK_DIR" \
  "" \
  "$USER_NAME" \
  "$USER_UID" \
  "$USER_GID" \
  $force
}

function build_image_dev() {
  local force="$1"
  echo ">>> ${FUNCNAME[0]} $force"

#  local dockerfile_path="$1"
#  local image_name="$2"
#  local work_dir="$3"
#  local requirements_file="$4"
#  local user_name="$5"
#  local user_uid="$6"
#  local user_gid="$7"
#  local force="$8"
#
#  chave_ini="python_base"
#  dockerfile=$(get_filename_path "$SDOCKER_WORKDIR" "$INIFILE_PATH" "dockerfile" "$chave_ini")
#  dockerfile_path="${SDOCKER_WORKDIR}/dockerfiles/${dockerfile}"
#  image_name="${chave_ini//_/-}"  # Substitui "_" por "-"

  docker_build "$DOCKERFILE" \
  "$PROJECT_NAME-dev" \
  "$WORK_DIR" \
  "" \
  "$USER_NAME" \
  "$USER_UID" \
  "$USER_GID" \
  $force
}

function build_python_nodejs() {
  local force="$1"
  echo ">>> ${FUNCNAME[0]} $force"

  chave_ini="python_base"
  dockerfile=$(get_filename_path "$SDOCKER_WORKDIR" "$INIFILE_PATH" "dockerfile" "$chave_ini")
  dockerfile_path="${SDOCKER_WORKDIR}/dockerfiles/${dockerfile}"
  image_name="${chave_ini//_/-}"  # Substitui "_" por "-"

  docker_build "$dockerfile_path" \
    "$image_name" \
    "" \
    "" \
    "" \
    "" \
    "" \
    "$force"
}

function docker_build_all() {
  local force=$1
  echo ">>> ${FUNCNAME[0]} $option"

#  if [ "$force" = "false" ]; then
#    echo_warning "Essa operação pode demorar um pouco. Deseja continuar?"
#  fi

  # TODO: gerar um único arquivo Dockerfile e compilar as imagens de uma única vez.
  # build_python_base $force
  # build_python_user $force
  # build_python_nodejs $force
  build_image_dev $force
}

function obter_nome_container() {
    ##
    # obter_nome_container
    #
    # Recupera o nome do container Docker associado a um serviço definido em um arquivo docker-compose.
    #
    # Esta função executa `docker compose ps -q` para obter o ID do container associado ao serviço,
    # e em seguida utiliza `docker inspect` para extrair o nome real do container.
    #
    # Parâmetros:
    #   $1 - Nome do serviço definido no docker-compose (ex: "vpn")
    #
    # Retorno:
    #   stdout - Nome do container (ex: "vpn_openconnect")
    #   código 0 - Sucesso (container em execução encontrado)
    #   código 1 - Falha (container não está em execução ou não foi encontrado)
    #
    # Exemplo de uso:
    #   compose_file="/caminho/docker-compose.yml"
    #   nome_container=$(obter_nome_container "$compose_file" "vpn") || exit 1
    #   echo "Container: $nome_container"
    #
    # Dependências:
    #   - docker
    #   - docker compose
    ##
    local service_name="$1"

    local container_id
    echo_debug ">>> $COMPOSE ps -q \"$service_name\""
    container_id=$($COMPOSE ps -q "$service_name")

    if [ -n "$container_id" ]; then
        echo_debug ">>> docker inspect --format '{{.Name}}' \"$container_id\" | cut -c2-"
        docker inspect --format '{{.Name}}' "$container_id" | cut -c2-
        return 0
    else
        echo_warning "O serviço \"$service_name\" não está em execução ou não foi encontrado no Compose."
        return 1
    fi
}

function check_service_in_docker_compose() {
    local dockercompose_file=$1
    local service=$2

    echo_debug ">>> grep -q \"service:\" \"$dockercompose_file\""
    if grep -q "service:" "$dockercompose_file"; then
        echo_debug "O serviço '${service}' existe no docker-compose."
        return 0
    else
        echo_debug "O serviço '${service}' NÃO existe no docker-compose."
        return 1
    fi
    # Exemplo de uso:
    # check_service_in_docker_compose "nome_do_servico"
}

function is_container_running() {
  ##
  # is_container_running
  #
  # Verifica se um container Docker associado a um serviço está em execução (status "Up").
  #
  # A função usa o comando `$COMPOSE ps` para verificar o status do serviço fornecido e
  # retorna um código de saída com base na verificação.
  #
  # Parâmetros:
  #   $1 - Nome do serviço (ex: "vpn")
  #
  # Variáveis esperadas:
  #   COMPOSE - Comando base para execução do docker compose, por exemplo: "docker compose -f ./docker-compose.yml"
  #
  # Retorno:
  #   0 - Se o container do serviço estiver rodando (Up)
  #   1 - Se o container do serviço não estiver rodando
  #
  # Exemplo de uso:
  #   if ! is_container_running "vpn"; then
  #       echo "O serviço VPN não está em execução."
  #   fi
  ##
  local _service_name="$1"

  # Verifica se o container está rodando
  echo_debug ">>>  $COMPOSE ps | grep -q \"${_service_name}.*Up\""
  if ! $COMPOSE ps | grep -q "${_service_name}.*Up"; then
    echo_warning "O container \"$_service_name\" não está inicializado."

    echo_debug "return: 1"
    return 1
  fi

  echo_debug "Container está em execução."
  echo_debug "return: 0"
  return 0
}

function container_failed_to_initialize() {
    ##
    # Função para tratamento de falhas na inicialização de containers Docker.
    #
    # Essa função chama handle_container_init_failure, que analisa erros específicos de inicialização
    # e tenta corrigi-los. Se houver uma falha crítica que não possa ser resolvida automaticamente,
    # o script é encerrado imediatamente com o código de retorno recebido.
    #
    # Parâmetros:
    #   $1 - Mensagem de erro (stderr)
    #   $2 - Nome do serviço Docker afetado (ex: "vpn")
    #   $3+ - Argumentos adicionais para a função auxiliar de tratamento
    #
    # Retorno:
    #   Encerra o script com o código de retorno da função handle_container_init_failure caso esta falhe.
    #
    # Exemplo de uso:
    #   if ! docker compose up -d vpn 2> err.log; then
    #       container_failed_to_initialize "$(cat err.log)" "vpn"
    #   fi
    #

    local exit_code=$?
    local error_message="$1"
    local _service_name="$2"
    local _option="${*:3}"

    echo ">>> ${FUNCNAME[0]} $_service_name $_option"

    # Chama a função que trata os erros de inicialização
    handle_container_init_failure "$error_message" "$_service_name" $_option
    local _handle_exit_code=$?

    # Encerra imediatamente caso handle_container_init_failure indique falha
    if [ $_handle_exit_code -ne 0 ]; then
        echo_error "Falha ao inicializar o container \"$_service_name\".
        erro: $error_message"
        exit $_handle_exit_code
    fi
}

#function check_option_d() {
#  local _option="$1"
#
#  if expr "$_option" : '.*-d' > /dev/null; then
#    return 0  # Verdadeiro (True)
#  else
#    return 1  # Falso (False)
#  fi
#}

function service_run() {
  local _service_name="$1"
  shift # Remover o primeiro argumento posicional ($1) -- Remove o nome do serviço da lista de argumentos
  local _option="$@"
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  if [ "$_service_name" = "$SERVICE_WEB_NAME" ]; then
    echo ">>> $COMPOSE run --rm -w $WORK_DIR -u jailton $_service_name $_option"
    $COMPOSE run --rm -w $WORK_DIR -u $USER_NAME "$_service_name" $_option
  else
    echo ">>> $COMPOSE run --rm $_service_name $_option"
    $COMPOSE run --rm "$_service_name" $_option
  fi
}

function service_web_exec() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  if [ "$(docker container ls | grep ${COMPOSE_PROJECT_NAME}-${_service_name}-1)" ]; then
    echo ">>> $COMPOSE exec $_service_name $_option"
    $COMPOSE exec "$_service_name" $_option
  else
    echo_warning "O serviço $_service_name não está em execução"
  fi
}

function _service_exec() {
  local _service_name="$1"
  shift # Remover o primeiro argumento posicional ($1) -- Remove o nome do serviço da lista de argumentos
  local _option="$@"
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"


  nome_container=$(obter_nome_container "$_service_name")

  echo_debug ">>> docker container ls | grep -q \"$nome_container\""
  if docker container ls | grep -q "$nome_container"; then
    if [ "$ARG_SERVICE" = "pgadmin" ]; then
      _option=$(echo $_option | sed 's/bash/\/bin\/sh/')
    fi
    echo ">>> $COMPOSE exec $_service_name $_option"
    $COMPOSE exec "$_service_name" $_option
  else
    service_run "$_service_name" $_option
  fi
}

function service_exec() {
  local _service_name="$1"
  shift # Remover o primeiro argumento posicional ($1) -- Remove o nome do serviço da lista de argumentos
  local _option="$@"
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  if [ "$ARG_SERVICE" = "$SERVICE_WEB_NAME" ]; then
    service_web_exec "$_service_name" $_option
  else
    _service_exec "$_service_name" $_option
  fi
}

function service_shell() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} "$_service_name" $_option"

  if ! is_container_running "$_service_name"; then
    echo_warning "Container $_service_name não está em execução!"
  fi

  if is_container_running "$_service_name"; then
    service_exec "$_service_name" bash $_option
  else
    service_run "$_service_name" bash $_option
  fi

  #OCI runtime exec failed: exec failed: container_linux.go:380: starting container process caused: exec: "bash": executable file not found in $PATH: unknown
}

function service_logs() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} "$_service_name" $_option"

  if [ "$_service_name" = "all" ]; then
    echo_info "Status dos serviços"
    echo ">>> $COMPOSE logs -f $_option"
    $COMPOSE logs -f $_option
  else
    if ! is_container_running "$_service_name"; then
      echo_warning "Container $_service_name não está em execução!"
    fi
    echo ">>> $COMPOSE logs -f $_option $_service_name"
    $COMPOSE logs -f $_option "$_service_name"
  fi
}

function service_stop() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

#  # Para o segundo caso com _service_name
#  declare -a _name_services
#  dict_get_and_convert "$_service_name" "${DICT_SERVICES_DEPENDENCIES[*]}" _name_services
#
#  for _nservice in "${_name_services[@]}"; do
#    if docker container ls | grep -q "${COMPOSE_PROJECT_NAME}-${_nservice}-1"; then
#      echo ">>> docker stop ${COMPOSE_PROJECT_NAME}-${_nservice}-1"
#      docker stop ${COMPOSE_PROJECT_NAME}-${_nservice}-1
#    fi
#  done
  if docker container ls | grep -q "${COMPOSE_PROJECT_NAME}-${_service_name}-1"; then
    echo ">>> docker stop ${COMPOSE_PROJECT_NAME}-${_service_name}-1"
    docker stop ${COMPOSE_PROJECT_NAME}-${_service_name}-1
  fi
}

function compose_service_db_get_host_port() {
  local return_func

  # Executa o comando dentro do contêiner

  echo_debug "$COMPOSE exec -T $SERVICE_DB_NAME bash -c \"
  source /scripts/utils.sh && get_host_port $POSTGRES_USER $POSTGRES_HOST $POSTGRES_PORT ******** \")
  "

  psql_output=$($COMPOSE exec -T $SERVICE_DB_NAME bash -c "
  export DEBUG=$DEBUG &&
  source /scripts/utils.sh && get_host_port $POSTGRES_USER $POSTGRES_HOST $POSTGRES_PORT $POSTGRES_PASSWORD ")

  return_func=$?
  echo_debug "return $return_func, $psql_output"

  echo "$psql_output"
  return $return_func
}

function compose_db_check_exists() {
  local host port return_func

  # Chamar a função para obter o host e a porta correta
  psql_output=$(compose_service_db_get_host_port)
  _return_func=$?

  if [ $_return_func -eq 0 ]; then
    read host port <<< $psql_output
  else
    echo_error "Não foi possível conectar ao banco de dados."
    echo "return: 1"
    exit 1
  fi

  # Executa o comando dentro do contêiner
  echo_debug "$COMPOSE exec -T $SERVICE_DB_NAME bash -c \"
  source /scripts/utils.sh && check_db_exists $POSTGRES_USER $host $port ******** $POSTGRES_DB\"
  "

  $COMPOSE exec -T "$SERVICE_DB_NAME" bash -c "
  export DEBUG=$DEBUG &&
  source /scripts/utils.sh && check_db_exists $POSTGRES_USER $host $port $POSTGRES_PASSWORD $POSTGRES_DB"
  return_func=$?

  echo "return: $return_func"
  return $return_func
}

function django_migrations_exists() {
  local host
  local port
  local return_func

  psql_output=$(compose_service_db_get_host_port)
  _return_func=$?

  psql_output=$(echo "$psql_output" | xargs)  # remove espaços

  # Se a função retornar com sucesso (_return_func igual a 1)
  if [ $_return_func -eq 0 ]; then
    # Extrai o host e a porta do output
    read -r host port <<< "$psql_output"
  fi

  local _psql="psql -h $host -p $port -U $POSTGRES_USER -d $POSTGRES_DB"

  # Definindo o comando psql para verificar a presença de migrações
  # -t: Remove o cabeçalho e as linhas em branco da saída.
  local psql_cmd="$_psql -tc 'SELECT COUNT(*) > 0 FROM django_session;'"

  psql_output=$($COMPOSE exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$SERVICE_DB_NAME" sh -c "$psql_cmd")
  return_func=$?
  echo "$psql_output"
  return $return_func
}

function service_db_wait() {
  local _service_name=$SERVICE_DB_NAME
  local host
  local port

  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  echo "--- Aguardando conexão com o servidor de banco de dados ..."

  # Define por padrão o retorno como falha
  _return_func=1

  # Loop until para continuar tentando até que _return_func seja igual a 1
  until [ $_return_func -eq 0 ]; do

    $COMPOSE logs --tail=4 $SERVICE_DB_NAME

    echo_warning "Aguarde ...
    Tentando conectar ao servidor de banco de dados POSTGRESQL:
    $POSTGRES_USER:******@$POSTGRES_HOST:$POSTGRES_PORT"

    # Chamada da função e captura de saída
    psql_output=$(compose_service_db_get_host_port)
    _return_func=$?

    echo "Host e porta obtidos: $psql_output"
    echo "Código de retorno da função: $_return_func"

    # Extrai o host e a porta do output
    # read -r host port <<< "$psql_output"

    # Pequena pausa antes de tentar novamente
    sleep 2
  done
  echo_success "Servidor de banco de dados está aceitando conexões."
}

function database_wait() {
  local _service_name=$SERVICE_DB_NAME
  echo ">>> ${FUNCNAME[0]} "$_service_name" $_option"

  service_db_wait

  echo ""
  echo "--- Verificando se o banco de dados \"$POSTGRES_DB\" existe ..."

  if ! compose_db_check_exists; then
    echo ""
    echo_warning "Banco \"$POSTGRES_DB\" não existe."
    echo "Deseja iniciar a restauração do dump agora?"
    read -r -p "Pressione 'S' para confirmar ou [ENTER] para ignorar: " resposta
    resposta=$(echo "$resposta" | tr '[:lower:]' '[:upper:]')  # Converter para maiúsculas

    if [ "$resposta" = "S" ]; then
      database_db_restore "$SERVICE_DB_NAME"
    else
      echo_error "Impossível continuar, banco \"$POSTGRES_DB\" não encontrado.
      Execute o comando \"sdocker db restore\" para restaurar o dump do banco.
      Certifique que o arquivo de dump existe na pasta \"[root_projeto]\dump\""
      exit 1
    fi
  else
    echo_success "Banco de dados \"$POSTGRES_DB\" encontrado!"
  fi

  echo ""
  echo "--- Verificando se a tabela \"django_session\" existe no banco \"$POSTGRES_DB\" ..."
  psql_output=$(django_migrations_exists)
  _return_func=$?
  if [ $_return_func -eq 1 ]; then
    echo ""
    echo_warning "Banco \"$POSTGRES_DB\" existe, porém tabela \"django_session\" não existe!"
    echo "Deseja iniciar a restauração do dump agora?"
    read -r -p "Pressione 'S' para confirmar ou [ENTER] para ignorar: " resposta
    resposta=$(echo "$resposta" | tr '[:lower:]' '[:upper:]')  # Converter para maiúsculas

    if [ "$resposta" = "S" ]; then
      database_db_restore "$SERVICE_DB_NAME"
      has_restore=$?
      # Verifica se o código de saída do comando anterior foi executado com falha
      if [ $has_restore -ne 0 ]; then
        exit 1
      fi

    else
      echo_error "Impossível continuar, banco \"$POSTGRES_DB\" continua vazio.
      Execute o comando \"sdocker db restore\" para restaurar o dump do banco.
      Certifique que o arquivo de dump existe na pasta \"[root_projeto]\dump\""
      exit 1
    fi
  else
    echo_success "Tabela \"django_session\" identificada!"
  fi

  echo ""
  echo "--- Aguardando banco de dados \"$POSTGRES_DB\" ficar pronto ..."

  psql_output=$(django_migrations_exists)
  _return_func=$?
  until [ $_return_func -eq 0 ]; do
    echo_warning "Aguarde ...
    O banco \"$POSTGRES_DB\" ainda não está pronto"
    psql_output=$(django_migrations_exists)
    _return_func=$?
    if [ $_return_func -eq 1 ]; then
      echo "Detalhes do erro: $psql_output"
    fi
    sleep 5
  done
  echo_success "Banco de dados \"$POSTGRES_DB\" está pronto para uso."
}

function database_create_role() {
  local _option="${@:2}"
  local _service_name=$SERVICE_DB_NAME
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  if [ $# -gt 2 ]; then
    echo_error "O número de argumentos é maior que 2."
    exit 1
  fi

  if [ -z "$_option" ]; then
    echo_error "Nome da role não informado."
    exit 1
  else
    role_name=$_option
  fi

  if ! is_container_running "$_service_name"; then
    echo_info "Inicializando o container db automaticamente ..."
    echo ">>> service_up $_service_name $_option -d"
    service_up $_service_name $_option -d
  fi

  service_db_wait

  # Monta o comando para criar a role
  _psql="psql -h $POSTGRES_HOST -p $POSTGRES_PORT -U $POSTGRES_USER -d $POSTGRES_DB"
  # -t: Remove o cabeçalho e as linhas em branco da saída.
  psql_cmd="$_psql -c 'CREATE ROLE \"$role_name\"';"

  # Executando o comando dentro do container Docker para criar a role
  result=$($COMPOSE exec -e PGPASSWORD=$POSTGRES_PASSWORD $_service_name sh -c "$psql_cmd")
  if [ $? -eq 0 ]; then
      echo_success "Role '$role_name' criada com sucesso."
  else
      echo_error "Erro ao criar a role '$role_name" #>&2
  fi
  # Exemplo de uso
  # criar_role "localhost" 5432 "postgres" "senha123" "nova_role"
}

function database_db_scp() {
  local _option="${@:2}"
  local _service_name=$SERVICE_DB_NAME

  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  if ! is_container_running "$_service_name"; then
    echo_info "Inicializando o container $_service_name automaticamente ..."
    echo ">>> service_up $_service_name $_option -d"
    service_up $_service_name $_option -d
    sleep 1
  fi

  service_db_wait

  # > /dev/null: redireciona apenas a saída padrão (stdout) para /dev/null, descartando todas as
  # saídas normais, mas permitindo que os erros (stderr) ainda sejam exibidos.

  echo ">>> $COMPOSE exec $_service_name sh -c \"
    apt-get update > /dev/null && apt-get install -y openssh-client > /dev/null
    scp -i $DBUSER_PEM_PATH $DOMAIN_NAME_USER@$DOMAIN_NAME:$DATABASE_REMOTE_DUMP_PATH /dump/$DATABASE_REMOTE_HOST.tar.gz
    \""
  $COMPOSE exec $_service_name sh -c "
    apt-get update > /dev/null && apt-get install -y openssh-client > /dev/null
    scp -i $DBUSER_PEM_PATH $DOMAIN_NAME_USER@$DOMAIN_NAME:$DATABASE_REMOTE_DUMP_PATH /dump/$DATABASE_REMOTE_HOST.tar.gz
    "
}

function database_db_dump() {
  local _option="$@"
  local _service_name=$SERVICE_DB_NAME
  echo ">>> ${FUNCNAME[0]} "$_service_name" $_option"

  echo "--- Realizando o dump do banco $POSTGRES_DB ... "

  _psql="psql -h $POSTGRES_HOST -p $POSTGRES_PORT -U $POSTGRES_USER"

  # Definindo a consulta para pegar o tamanho do banco de dados
  # -t: Remove o cabeçalho e as linhas em branco da saída.
  psql_cmd="$_psql -d postgres -tc \"SELECT pg_database_size('$POSTGRES_DB');\""

  # Executando o comando dentro do container Docker para obter o tamanho do banco de dados
  result=$($COMPOSE exec -e PGPASSWORD=$POSTGRES_PASSWORD $_service_name sh -c "$psql_cmd")

  # Verificando se a variável result contém um valor válido
  result=$(echo $result | xargs)  # Remove espaços extras

  # Definir o comando pg_dump com pv e gzip
  pg_dump_cmd="pg_dump -U $POSTGRES_USER -h $POSTGRES_HOST -p $POSTGRES_PORT $POSTGRES_DB | \
  pv -c -s $result -N dump | \
  gzip > /dump/$POSTGRES_DB.sql.gz"

  if is_container_running "$_service_name"; then
    echo ">>> Executando: $COMPOSE exec -e PGPASSWORD=$POSTGRES_PASSWORD $_service_name sh -c \"$pg_dump_cmd\""
    $COMPOSE exec -e PGPASSWORD="$POSTGRES_PASSWORD" $_service_name sh -c "
    apt-get update && apt-get install -y pv gzip &&
    $pg_dump_cmd"
  else
    $COMPOSE run --rm --no-deps -e PGPASSWORD="$POSTGRES_PASSWORD" $_service_name sh -c "
    apt-get update && apt-get install -y pv gzip &&
    $pg_dump_cmd"
  fi

  echo ">>> service_exec $_service_name chmod 644 /dump/$POSTGRES_DB.sql.gz"
  service_exec "$_service_name" chmod 644 /dump/$POSTGRES_DB.sql.gz

  # Verifica se o código de saída do comando anterior foi executado com falha
  if [ $? -ne 0 ]; then
    echo_warning "Falha ao restaurar dump do banco $POSTGRES_DB"
  else
    echo_info "Backup realizado com sucesso!"
  fi
}

function database_db_restore() {
  local _option="${@:2}"
  local _service_name=$SERVICE_DB_NAME

  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  if ! is_container_running "$_service_name"; then
    echo_info "Inicializando o container db automaticamente ..."
    echo ">>> service_up $_service_name $_option -d"
    service_up $_service_name $_option -d
  fi

  service_db_wait

  service_exec "$_service_name" touch /dump/restore.log
  service_exec "$_service_name" chmod 777 /dump/restore.log

  mkdir -p $DIR_DUMP

  local _falha=1
  local _retorno_func=0
  echo "--- Iniciando processo de restauração do dump ..."

  service_exec "$_service_name" /docker-entrypoint-initdb.d/init_database.sh $_option

  # Verifica o código de saída do comando anterior foi executado com sucesso
  _retorno_func=$?
  echo "Código de retorno:  $_retorno_func"
  if [ "$_retorno_func" -eq 0 ]; then
    _falha=0
    echo_success "A restauração foi realizada com sucesso!"
    echo ""
    echo "Deseja visualizar o arquivo de log gerado?"
    read -r -p "Pressione 'S' para confirmar ou [ENTER] para ignorar: " resposta
    resposta=$(echo "$resposta" | tr '[:lower:]' '[:upper:]')  # Converter para maiúsculas

    if [ "$resposta" = "S" ]; then
      cat "$DIR_DUMP/restore.log"
    fi
  else
    echo_error "Impossível restauarar o dump. Veja os erros acima."
  fi
  return $_falha
}

function _service_db_up() {
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"
  local _service_name=$1
  local _option="${@:2}"

  local psql

  if docker container ls | grep -q "${COMPOSE_PROJECT_NAME}-${_service_name}-1"; then
    echo_warning "O container Postgres já está em execução."
  else
    echo "$COMPOSE up $_option $_service_name"
    error_message=$($COMPOSE up $_option "$_service_name" 2>&1 | tee /dev/tty)
    container_failed_to_initialize "$error_message" "$_service_name" $_option
  fi

  if [ "$_service_name" != "$SERVICE_DB_NAME" ] && is_container_running "$_service_name"; then
    service_db_wait

    # Altera o valor de max_locks_per_transaction no sistema do PostgreSQL
    # temporariamente par a sessão atual: SET max_locks_per_transaction = 250;
    # permanentemente: ALTER SYSTEM SET max_locks_per_transaction = 250;
    _psql="psql -h $POSTGRES_HOST -p $POSTGRES_PORT -U $POSTGRES_USER -d $POSTGRES_DB"
    # -t: Remove o cabeçalho e as linhas em branco da saída.
    local psql_cmd="$_psql -tc 'ALTER SYSTEM SET max_locks_per_transaction = ${POSTGRES_MAX_LOCKS_PER_TRANSACTION:-250};'"
    $COMPOSE exec -e PGPASSWORD="$POSTGRES_PASSWORD" "$SERVICE_DB_NAME" sh -c "$psql_cmd"
  fi

}

function command_web_django_manage() {
  local _service_name="$1"
  shift # Remover o primeiro argumento posicional ($1) -- Remove o nome do serviço da lista de argumentos
  local _option="$@"
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  if docker container ls | grep -q "${COMPOSE_PROJECT_NAME}-${_service_name}-1"; then
    service_exec "$_service_name" python manage.py $_option
  else
    database_wait
    service_run "$_service_name" python manage.py $_option
  fi
}

function command_web_test_behave() {
  local _service_name="$1"
  shift # Remover o primeiro argumento posicional ($1) -- Remove o nome do serviço da lista de argumentos
  local _option="$*"
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  database_wait

  $COMPOSE exec -T "$SERVICE_DB_NAME" bash -c "source /scripts/create_template_testdb.sh && check_template_testdb_exists '$POSTGRES_HOST' '$POSTGRES_PORT' '$POSTGRES_USER' '$POSTGRES_DB' '$POSTGRES_PASSWORD' '$TEMPLATE_TESTDB'"
  _return_func=$?
  if [ "$_return_func" -eq 0 ]; then
      echo_warning "Database template \"$TEMPLATE_TESTDB\" existe!"
      sleep 0.5
  else
    echo_info "Deseja rodar o teste a partir de um database template?"
    read -r -p "Pressione 'S' para confirmar ou [ENTER] para ignorar: " resposta
    resposta=$(echo "$resposta" | tr '[:lower:]' '[:upper:]')  # Converter para maiúsculas

    if [ "$resposta" == "S" ]; then
      # Chama a função create_template_testdb passando os argumentos necessários
      echo ">>> $COMPOSE exec -T $SERVICE_DB_NAME ' bash -c \"source /scripts/create_template_testdb.sh && create_template_testdb '$POSTGRES_HOST' '$POSTGRES_PORT' '$POSTGRES_USER' '$POSTGRES_DB' '*********' '$TEMPLATE_TESTDB' \""

      $COMPOSE exec -T "$SERVICE_DB_NAME" bash -c "source /scripts/create_template_testdb.sh && create_template_testdb '$POSTGRES_HOST' '$POSTGRES_PORT' '$POSTGRES_USER' '$POSTGRES_DB' '$POSTGRES_PASSWORD' '$TEMPLATE_TESTDB'"
      _return_func=$?
      if [ $_return_func -eq 0 ]; then
        echo_success "Template \"$TEMPLATE_TESTDB\" criado com sucesso!"
        echo_info "Edite o arquivo de configuração ($SETTINGS_LOCAL_FILE) e inclua na variável DATABASES as linhas:
DATABASES = {
    'default': {
        ...
        'TEST': {
            'TEMPLATE': 'template_testdb',
        },
    }
}
      "
      echo_info "Execute novamente o <<service docker>> para dar continuidade com os testes."
      exit 0
      else
        echo_error "Faha ao criar o database template de teste."
        exit 1
      fi
    fi
  fi

  command="python manage.py behave --behave_format progress --behave_stop --noinput"
  if docker container ls | grep -q "${COMPOSE_PROJECT_NAME}-${_service_name}-1"; then
    service_exec "$_service_name" "$command" $_option
  else
    service_run "$_service_name" "$command" $_option
  fi
}

function command_web_django_debug() {
# -----------------------------------------------------------------------------
# Função: command_web_django_debug
# Objetivo: Inicializa o serviço Django em modo debug utilizando runserver_plus,
#           garantindo que todas as dependências estejam ativas e a porta esteja disponível.
#
# Parâmetros:
#   $1 - Nome do serviço Docker (ex: "web")
#   $2 - Porta a ser utilizada (opcional; se não informado, usa APP_PORT)
#   $@ - Demais opções a serem passadas ao runserver_plus
#
# Uso:
#   service docker web debug 8002 [opções adicionais]
#
# Dependências:
#   - docker compose
#   - django-extensions instalado no serviço alvo
# -----------------------------------------------------------------------------
  local _service_name="$1"
  shift # Remover o primeiro argumento posicional ($1) -- Remove o nome do serviço da lista de argumentos
  local _port="$1"
  shift
  local _option="$*"
  local execucao_liberada="true"
  echo ">>> ${FUNCNAME[0]} $_service_name $_port $_option"

  if [ -z "$_port" ]; then
    _port="$APP_PORT"
    echo_warning "Porta não fornecida, usando valor padrão $_port."
  fi
  if ! check_port "$_port"; then
    echo_error "A porta $_port está em uso. Impossível continuar!"
    echo_info "Execute o comando novamente passando um número de porta diferente,
     Exemplo: <<service docker>> web debug 8002
     Outra alternativa é encerre o serviço que está usando essa porta."
    exit 1
  fi

  declare -a _name_services
  get_dependent_services "$SERVICE_DEBUG_NAME" _name_services
  for _sname in "${_name_services[@]}"; do
    is_container_running "$_sname"
    _return_func=$?
    if [ "$_return_func" -eq 1 ]; then
      execucao_liberada="false"
      echo_info "Caso queira inicializar o serviço \"${_sname}\", execute \"<<service docker>> $_sname up -d\"."
    fi
  done
  if [ "$execucao_liberada" = "false" ]; then
    echo_warning "Este comando (${_service_name}) depende dos serviços listados acima para funcionar."
    echo_info "Você pode inicializar todos eles subindo o serviço \"${_service_name}\" (\"<<service docker>> ${_service_name} up\") e
    executando \"<<service docker>> ${_service_name} debug <<port_number>>\" em outro terminal."
    exit 1
  fi

  database_wait
  export "APP_PORT=${_port}"
  # Verificar se o django-extensions está instalado
  if ! $COMPOSE run --rm -w $WORK_DIR -u $USER_NAME "$_service_name" python -c "import django_extensions" &>/dev/null; then
    echo_warning "django-extensions não está instalado. Instalando..."
    $COMPOSE run --rm -w $WORK_DIR -u $USER_NAME "$_service_name" pip install django-extensions
  fi

  # Executar o runserver_plus
  echo ">>> $COMPOSE run --rm -w $WORK_DIR -u $USER_NAME --service-ports $_service_name python manage.py runserver_plus 0.0.0.0:${_port} $_option"
  $COMPOSE run --rm -w $WORK_DIR -u $USER_NAME --service-ports "$_service_name" python manage.py runserver_plus 0.0.0.0:${_port} $_option

  export "APP_PORT=${APP_PORT}"
}

function command_pre_commit() {
  local _service_name="$1"
  shift # Remover o primeiro argumento posicional ($1) -- Remove o nome do serviço da lista de argumentos
  local _option="$@"
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"
#
  if docker container ls | grep -q "${COMPOSE_PROJECT_NAME}-${_service_name}-1"; then
    echo ">>> $COMPOSE exec $_service_name bash -c \"id && git config --global --add safe.directory $WORK_DIR && pre-commit run $_option --from-ref origin/${GIT_BRANCH_MAIN} --to-ref HEAD\""
    $COMPOSE exec "$_service_name" bash -c "id && git config --global --add safe.directory $WORK_DIR && pre-commit run $_option --from-ref origin/${GIT_BRANCH_MAIN} --to-ref HEAD"
  else
    echo ">>> $COMPOSE run --rm -w $WORK_DIR -u $USER_NAME --no-deps $_service_name bash -c \"id && git config --global --add safe.directory $WORK_DIR && pre-commit run $_option --from-ref origin/${GIT_BRANCH_MAIN} --to-ref HEAD\""
    $COMPOSE run --rm -w $WORK_DIR -u $USER_NAME --no-deps "$_service_name" bash -c "id && git config --global --add safe.directory $WORK_DIR && pre-commit run $_option --from-ref origin/${GIT_BRANCH_MAIN} --to-ref HEAD"
  fi
}

function command_git() {
  local _service_name="$1"
  shift # Remover o primeiro argumento posicional ($1) -- Remove o nome do serviço da lista de argumentos
  local _option="$@"
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

#  command_pre_commit "$_service_name" $_option

  if docker container ls | grep -q "${COMPOSE_PROJECT_NAME}-${_service_name}-1"; then
    echo ">>> $COMPOSE exec $_service_name bash -c \"git $_option\""
    $COMPOSE exec "$_service_name" bash -c "git $_option"
  else
    echo ">>> $COMPOSE run --rm -w $WORK_DIR -u $USER_NAME --no-deps "$_service_name" bash -c \"git $_option\""
    $COMPOSE run --rm -w $WORK_DIR -u $USER_NAME --no-deps "$_service_name" bash -c "git $_option"
  fi
}

function _service_web_up() {
  local _service_name=$1
  shift
  local _option="$*"
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  database_wait

  echo ">>> $COMPOSE up $_option $_service_name"
  error_message=$($COMPOSE up $_option "$_service_name" 2>&1 | tee /dev/tty)
  container_failed_to_initialize "$error_message" "$_service_name" $_option
}

function _service_all_up() {
  local _option="${@:1}"
  echo ">>> ${FUNCNAME[0]} $_option"

  service_names=($(get_service_names))

  # Itera sobre o array retornado pela função
  for _name_service in "${service_names[@]}"; do
    _service_up "$_name_service" -d $_option
  done
}

##############################################################################
#Funções auxiliares novas
# Obtém o nome efetivo da rede do Compose (ex.: suap_suap-network)
compose_network_name() {
  # Nome lógico da rede no docker-compose.yml
  local logical="${1:-suap-network}"
  # Nome do projeto Compose (prefixo dos recursos)
  local proj="${COMPOSE_PROJECT_NAME:-$(basename "$PWD")}"
  printf '%s_%s\n' "$proj" "$logical"
}

# Garante que a rede do Compose exista (cria com IPAM se necessário)
ensure_compose_network() {
  local net_name
  net_name="$(compose_network_name "suap-network")"

  if docker network inspect "$net_name" >/dev/null 2>&1; then
    return 0
  fi

  # Usa as variáveis já previstas no .env
  local subnet="${DOCKER_IPAM_CONFIG_SUBNET:-}"
  local gateway="${DOCKER_IPAM_CONFIG_GATEWAY_IP:-}"

  if [ -n "$subnet" ] && [ -n "$gateway" ]; then
    echo_info "Criando rede '${net_name}' com subnet ${subnet} e gateway ${gateway}..."
    docker network create --driver bridge \
      --subnet "$subnet" \
      --gateway "$gateway" \
      "$net_name"
  else
    echo_info "Criando rede '${net_name}' com configuração padrão (sem IPAM explícito)..."
    docker network create --driver bridge "$net_name"
  fi
}

# Para e remove serviços passados como parâmetros (ignora erros)
stop_and_rm_services() {
  local svcs=("$@")
  [ "${#svcs[@]}" -eq 0 ] && return 0
  echo_info "Parando serviços: ${svcs[*]}"
  $COMPOSE stop "${svcs[@]}" || true
  echo_info "Removendo containers: ${svcs[*]}"
  $COMPOSE rm -f "${svcs[@]}" || true
}

# Extrai o nome do container em conflito a partir da mensagem de erro do Docker.
parse_conflict_container_name() {
  awk '
    match($0, /name "\/([^"]+)".*already in use/, m) { print m[1]; found=1; exit }
    END { if (!found) exit 1 }
  '
}

# Pergunta ao usuário (S/n). Retorna 0 para "sim", 1 para "não".
confirmar_encerramento_externo() {
  local msg="$1"
  local resposta
  echo_warning "$msg"
  read -r -p "Deseja encerrar e remover o container externo? [s/N]: " resposta
  resposta="$(echo "${resposta:-N}" | tr '[:lower:]' '[:upper:]')"
  if [[ "$resposta" == "S" || "$resposta" == "SIM" || "$resposta" == "Y" || "$resposta" == "YES" ]]; then
    return 0
  fi
  return 1
}

# Resolve conflito de nome de container.
# - Se for container do MESMO projeto (label com.docker.compose.project == $COMPOSE_PROJECT_NAME): remove automaticamente.
# - Se for de OUTRO projeto/sem label: informa o contexto e pergunta se pode encerrar/remover.
#   Retorna:
#     0 -> conflito resolvido (nome liberado)
#     1 -> usuário negou/erro ao resolver (não reexecutar up automaticamente)
resolve_container_name_conflict() {
  local cname="$1"
  [ -z "$cname" ] && return 1

  local cid
  cid="$(docker ps -a --filter "name=^/${cname}$" -q)"
  if [ -z "$cid" ]; then
    echo_warning "Conflito reportado para '${cname}', porém o container não foi localizado ao inspecionar."
    return 0
  fi

  local proj_label
  proj_label="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project"}}' "$cid" 2>/dev/null || true)"

  if [ -n "$proj_label" ] && [ "$proj_label" = "$COMPOSE_PROJECT_NAME" ]; then
    echo_info "Removendo container órfão do próprio projeto (${cname}, id=${cid})..."
    docker rm -f "$cid" >/dev/null 2>&1 || true
    return 0
  fi

  # Outro projeto/sem label → solicitar autorização
  local contexto="${proj_label:-desconhecido}"
  echo_warning "O container '${cname}' pertence a outro contexto (project='${contexto}')."
  if confirmar_encerramento_externo "Encerrar este container pode impactar outro ambiente. Continuar?"; then
    echo_info "Encerrando/removendo '${cname}' (id=${cid}) por solicitação do usuário..."
    docker stop "$cid" >/dev/null 2>&1 || true
    docker rm -f "$cid" >/dev/null 2>&1 || true
    return 0
  else
    echo_error "Operação cancelada pelo usuário. O serviço não será iniciado enquanto o conflito persistir."
    return 1
  fi
}
##############################################################################

function _service_up() {
  local _option="${*:2}"
  local _service_name="$1"
  local _nservice
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  if [ "$_service_name" = "all" ]; then
    _service_all_up "$_option"

  elif [ "$_service_name" = "$SERVICE_DB_NAME" ]; then
    _service_db_up "$_service_name" $_option

  elif [ "$_service_name" = "$SERVICE_WEB_NAME" ]; then
    _service_web_up "$_service_name" $_option

  else
    _nservice=$(get_server_name "${_service_name}")
    echo ">>> $COMPOSE up $_option $_nservice"

    # Execução inicial e captura de saída
    error_message=$($COMPOSE up $_option "$_nservice" 2>&1 | tee /dev/tty)

    # Caso 1: container não conectado à rede do Compose
    if echo "$error_message" | grep -q "is not connected to the network .*suap-network"; then
      recover_service_disconnected_from_network "$_nservice"
      error_message=$($COMPOSE ps -a 2>&1)
    fi

    # Caso 2: falha ao remover a rede por endpoints ativos
    if echo "$error_message" | grep -q "has active endpoints"; then
      recover_network_active_endpoints_on_remove "$_nservice"
      error_message=$($COMPOSE ps -a 2>&1)
    fi

    # Caso 3: rede existente sem labels do Compose
    if echo "$error_message" | grep -Eq "was not created by compose|incorrect label com\.docker\.compose\.network"; then
      recover_compose_network_label_mismatch "$_nservice"
      error_message=$($COMPOSE ps -a 2>&1)
    fi

    # Caso 4: conflito de nome de container (already in use)
    if echo "$error_message" | grep -q "is already in use by container"; then
      local conflict_name
      conflict_name="$(printf "%s\n" "$error_message" | parse_conflict_container_name)" || conflict_name=""
      if [ -n "$conflict_name" ]; then
        if resolve_container_name_conflict "$conflict_name"; then
          echo_info "Tentando novamente subir o serviço '${_nservice}' após resolver o conflito de nome..."
          error_message=$($COMPOSE up $_option "$_nservice" 2>&1 | tee /dev/tty)
        else
          :
        fi
      else
        echo_warning "Conflito de nome detectado, porém não foi possível extrair o nome do container."
      fi
    fi

    # Caso 5: erro de networking "Address already in use"
    if echo "$error_message" | grep -q "failed to set up container networking: Address already in use"; then
      if recover_address_already_in_use_for_service "$_nservice"; then
        echo_info "Tentando novamente subir o serviço '${_nservice}' após liberar/ajustar o endereço IP..."
        error_message=$($COMPOSE up $_option "$_nservice" 2>&1 | tee /dev/tty)
      else
        :
      fi
    fi

    # Handler padrão já existente
    container_failed_to_initialize "$error_message" "$_service_name" $_option
  fi
}

function service_up() {
  local _option="${*:2}"
  local _service_name=$1
#  local _name_services=($(string_to_array $(dict_get "$ARG_SERVICE" "${DICT_SERVICES_DEPENDENCIES[*]}")))

  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  # Obtem os serviços que dependem de $A_service_name
  declare -a _name_services
  dict_get_and_convert "$_service_name" "${DICT_SERVICES_DEPENDENCIES[*]}" _name_services

  for _nservice in "${_name_services[@]}"; do
    _service_up "$_nservice" -d $_option
  done
    _service_up "$_service_name" $_option
}

function remove_all_containers() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  # Obtém todos os nomes de containers que estão listados pelo docker compose ps -a
  local container_names=$($COMPOSE ps -a --format "{{.Names}}")

  if [ -z "$container_names" ]; then
#      echo "Nenhum container encontrado para remover."
      return 0
  fi

  # Itera sobre cada nome de container e os remove
  for container in $container_names; do
      echo ">>> docker stop $container"
      docker stop "$container"

      echo ">>> docker rm $container"
      docker rm  "$container"
  done
}

function _service_down() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  if [ $_service_name = "all" ]; then
    echo ">>> $COMPOSE down --remove-orphans $_option"
    $COMPOSE down --remove-orphans $_option

    remove_all_containers "$_service_name" $_option
  else
    if docker container ls | grep -q "${COMPOSE_PROJECT_NAME}-${_service_name}-1"; then
      echo ">>> docker stop ${COMPOSE_PROJECT_NAME}-${_service_name}-1"
      docker stop ${COMPOSE_PROJECT_NAME}-${_service_name}-1

      echo ">>> docker rm ${COMPOSE_PROJECT_NAME}-${_service_name}-1"
      docker rm ${COMPOSE_PROJECT_NAME}-${_service_name}-1
    else
      echo ">>> $COMPOSE down ${_service_name} $_option"
      $COMPOSE down ${_service_name} $_option
    fi
  fi
}

function service_down() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  # Prevenção contra remoção acidental de volumes
    if echo "$_option" | grep -qE "(--volumes|-v)"; then
    echo_warning "Cuidado: O uso de --volumes ou -v pode remover os volumes do banco de dados!"
    echo_info "Tem certeza de que deseja remover os volumes? Isso pode apagar o banco de dados."
    read -r -p "Pressione 'S' para confirmar ou [ENTER] para ignorar: " resposta
    resposta=$(echo "$resposta" | tr '[:lower:]' '[:upper:]')  # Converter para maiúsculas

    if [ "$resposta" != "S" ]; then
      echo_warning "Operação cancelada pelo usuário."
      return 1  # Interrompe a função para evitar remoção acidental
    fi
  fi

  declare -a _name_services
  dict_get_and_convert "$_service_name" "${DICT_SERVICES_DEPENDENCIES[*]}" _name_services

  for _name_service in "${_name_services[@]}"; do
    _service_down $_name_service $_option
  done
  _service_down $_service_name $_option
}

function service_restart() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  #  if [ $_service_name = "all" ]; then
  service_down $_service_name $_option
  service_up $_service_name -d $_option
  #  else
  #    service_down $_service_name $_option
  #    service_up $_service_name -d $_option
  #  fi

}

function service_build() {
  local _service_name=$1
  local _option="${@:2}"
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  local force="false"
  if echo "$_option" | grep -q -- "--force"; then
    read _option arg_build <<< $_option
    force="true"
    if [ "$_option" = "--force" ]; then
      _option=""
    fi
  fi

  export DOCKER_BUILDKIT=1

  echo ">>> $COMPOSE build --no-cache $_service_name $_option"
  error_message=$($COMPOSE build --no-cache "$_service_name" $_option 2>&1 | tee /dev/tty)

  # Detecta erro de imagem dependente não encontrada
  if echo "$error_message" | grep -qE "failed to solve: .*: failed to resolve source metadata for .*: pull access denied, repository does not exist|authorization failed"; then
    echo_warning ">>> Imagem de dependência não encontrada localmente. Construindo todas as imagens..."
    $COMPOSE build --no-cache
    # Após construir todas, tenta novamente apenas o serviço solicitado (pode ser opcional)
    echo_warning ">>> Reexecutando build do serviço $_service_name"
    $COMPOSE build --no-cache "$_service_name" $_option
    return $?
  fi
}

function service_deploy() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  local force="false"
  if echo "$_option" | grep -q -- "--force"; then
    read _option arg_build <<< $_option
    force="true"
    if [ "$_option" = "--force" ]; then
      _option=""
    fi
  fi

  service_down "$_service_name" -v $_option
#  docker_build_all "$force"

  service_names=($(get_service_names))

  # Itera sobre o array retornado pela função
  for _name_service in "${service_names[@]}"; do
    service_build "$_name_service" $_option
  done

#  service_build "$SERVICE_WEB_NAME" $_option
}

function service_redeploy() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"
  service_undeploy
  service_deploy
}

function service_undeploy() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"
  # Opção -v remove todos os volumens atachado
  service_down "$_service_name" -v $_option

  echo ">>> rm -rf docker/volumes"
  rm -rf docker/volumes
}

function service_status() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  echo ">>> $COMPOSE ps -a"
  $COMPOSE ps -a
}

function command_db_psql() {
  local _option="${@:2}"
  local _service_name=$1
  echo ">>> ${FUNCNAME[0]} $_service_name $_option"

  service_db_wait

  echo ">>> service_exec $_service_name psql -U $POSTGRES_USER $_option"
  service_exec "$_service_name" psql -U "$POSTGRES_USER" $_option
  #-d $POSTGRES_DB $@
}

##############################################################################
### Tratamento para Ctrl+C
##############################################################################

# Função que será chamada quando o script for interrompido
function handle_sigint {
  echo_warning "Interrompido com Ctrl+C. "
  echo ">>> ${FUNCNAME[0]} $ARG_SERVICE $ARG_COMMAND $ARG_OPTIONS"

  local _service_name=$(get_server_name "$ARG_SERVICE")

  if [ "$ARG_COMMAND" = "up" ]; then
    if docker container ls | grep -q "${COMPOSE_PROJECT_NAME}-${_service_name}-1"; then
      echo ">>> docker stop ${COMPOSE_PROJECT_NAME}-${_service_name}-1"
      docker stop ${COMPOSE_PROJECT_NAME}-${_service_name}-1
    fi
  fi
  exit 0
}

# Configura o trap para capturar o sinal SIGINT (Ctrl+C)
trap handle_sigint SIGINT

##############################################################################
### TRATAMENTO PARA VALIDAR OS ARGUMENTOS PASSADOS
##############################################################################
# Função principal que orquestra a execução
function main() {
#  set -x  # Ativa o modo de depuração para verificar a execução
  local arg_count=$#
  declare -a specific_commands_local
  dict_get_and_convert "$ARG_SERVICE" "${DICT_SERVICES_COMMANDS[*]}" specific_commands_local


  local services_local=($(dict_keys "${DICT_SERVICES_COMMANDS[*]}"))
#  local all_commands_local=("${specific_commands_local[@]}")
#  all_commands_local+=("${COMMANDS_COMUNS[@]}")
  local all_commands_local=("${COMMANDS_COMUNS[@]}")

  error_danger=""
  error_warning=""

  verify_arguments "$ARG_SERVICE" "$ARG_COMMAND" "${services_local[*]}" "${specific_commands_local[*]}" "${all_commands_local[*]}" "$arg_count" error_danger error_warning
  argumento_valido=$?

  # Verifica se o argumento existe, código diferente de 1.
  if [ $argumento_valido -ne 1 ]; then
    if [ "$TIPO_PROJECT" = "$PROJECT_DJANGO" ]; then
      create_pre_push_hook "$COMPOSE_PROJECT_NAME" "$COMPOSE" "$SERVICE_WEB_NAME" "$USER_NAME" "$WORK_DIR" "$GIT_BRANCH_MAIN"
    fi

    # Processa os comandos recebidos
    process_command "$arg_count" "$service_exists"
  else
    print_error_messages "$error_danger" "$error_warning"
  fi
  exit 1

}

if [ "$PROJECT_ROOT_DIR" != "$SDOCKER_WORKDIR" ]; then
  if [ "$LOGINFO" = "true" ]; then
    echo_warning "VARIÁVEL \"LOGINFO=$LOGINFO\". Defina  \"LOGINFO=false\"  para  NÃO  mais
    exibir as mensagens informativas acima!"
  else
    echo_warning "VARIÁVEL \"LOGINFO=$LOGINFO\". Caso deseje exibir mensagens
    informativas, defina a variável \"LOGINFO=true\" no arquivo ${DEFAULT_PROJECT_ENV}"
  fi

  # Chama a função principal
  main "$@"
fi
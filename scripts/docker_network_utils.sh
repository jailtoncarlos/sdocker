#!/bin/bash


##############################################################################
# ARQUIVO: docker_network_utils.sh
# DESCRIÇÃO: Funções utilitárias para gestão e validação de sub-redes e IPs em Docker.
#
# DEPENDÊNCIAS:
#   - util.sh (deve ser carregado antes deste script)
##############################################################################

# Carregando dependências
source "$(dirname "${BASH_SOURCE[0]}")/utils.sh"

### VALIDAÇÃO E VERIFICAÇÃO DE IP E SUBREDE DOCKER ###
# - verificar_ip_gateway_em_uso
# - verificar_subnet_em_uso

### BUSCA DE IP OU SUBREDE DISPONÍVEL ###
# - encontrar_ip_disponivel
# - determinar_docker_ipam_config

### CONVERSÕES ENTRE IP E CIDR ###
# - ip_to_int
# - cidr_to_range

### VERIFICAÇÃO DE CONFLITOS COM REDES LOCAIS ###
# - verificar_conflito_interfaces_locais
# - verificar_conflito_interfaces_windows

### GERENCIAMENTO DE SUBREDE E SUGESTÃO AUTOMÁTICA ###
# - verificar_sobreposicao_subrede
# - encontrar_subrede_disponivel
# - sugerir_subrede_disponivel

##############################################################################
### VALIDAÇÃO E VERIFICAÇÃO DE IP E SUBREDE DOCKER ###
##############################################################################
function verificar_ip_gateway_em_uso() {
    ##
    # verificar_ip_gateway_em_uso
    #
    # Verifica se um IP específico está sendo utilizado como gateway em alguma rede Docker existente.
    #
    # Parâmetros:
    #   gateway_ip (string): Endereço IP do gateway a ser verificado (ex: "172.30.0.1").
    #
    # Retorno:
    #   0 - Se o IP do gateway já estiver em uso por alguma rede Docker.
    #   1 - Se o IP do gateway não estiver em uso (disponível).
    #
    # Exemplo de uso:
    #   if verificar_ip_gateway_em_uso "172.30.0.1"; then
    #       echo "Gateway em uso."
    #   else
    #       echo "Gateway disponível."
    #   fi
    ##
    local gateway_ip="$1"
    echo_debug "args: $@"

    # Validar que é um IP válido (não CIDR)
    if ! [[ $gateway_ip =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo_error "Informe um IP válido, não um CIDR. Entrada recebida: $gateway_ip"
        echo_debug "return: 2"
        return 2
    fi

    if docker network inspect --format '{{range .IPAM.Config}}{{.Gateway}}{{"\n"}}{{end}}' $(docker network ls -q) | grep -Fxq "$gateway_ip"; then
        echo_debug "IP Gateway $gateway_ip em uso"
        echo_debug "return: 0"
        return 0  # Gateway em uso
    fi
    echo_debug "IP Gateway $gateway_ip disponível"
    echo_debug "return: 1"
    return 1  # Gateway disponível
}

function verificar_subnet_em_uso() {
    ##
    # verificar_subnet_em_uso
    #
    # Verifica se uma sub-rede específica já está sendo usada por redes Docker existentes.
    #
    # Parâmetros:
    #   subnet (string): Sub-rede no formato CIDR a ser verificada (ex: "172.19.0.0/16").
    #
    # Retorno:
    #   1 - Se a sub-rede não estiver em uso.
    #   0 - Se a sub-rede estiver em uso por alguma rede Docker existente.
    #
    # Exemplo de uso:
    #   if verificar_subnet_em_uso "172.19.0.0/16"; then
    #      echo "Sub-rede em uso."
    #   else
    #      echo "Sub-rede disponível."
    #   fi
    ##
    local subnet="$1"
    echo_debug "args: $@"

    local network_id rede_atual

    while read -r network_id; do
        rede_atual=$(docker network inspect "$network_id" --format '{{(index .IPAM.Config 0).Subnet}}')
        if [[ "$rede_atual" == "$subnet" ]]; then
            echo_debug "Sub-rede $subnet está em uso"
            echo_debug "return: 0"
            return 0  # Sub-rede está em uso
        fi
    done < <(docker network ls --filter driver=bridge -q)

    echo_debug "Sub-rede $subnet está disponível"
    echo_debug "return: 1"
    return 1  # Sub-rede está disponível
}

##############################################################################
### BUSCA DE IP OU SUBREDE DISPONÍVEL ###
##############################################################################
function encontrar_ip_disponivel() {
    # no sistema, começando a partir de uma base fornecida (ex: "172.19").
    #
    # A função itera sobre o terceiro octeto (0 a 254) construindo sub-redes e testando:
    #   - Se a sub-rede está em uso (via verificar_subnet_em_uso)
    #   - Se o IP do gateway está em uso (via verificar_ip_gateway_em_uso)
    #
    # Se encontrar uma combinação disponível, retorna:
    #   <subrede_cidr> <gateway_ip>
    #
    # Parâmetros:
    #   $1 - base_ip: os dois primeiros octetos da sub-rede base (ex: "172.19")
    #   $2 - mask: máscara CIDR a ser aplicada (ex: "16")
    #
    # Dependências:
    #   - Funções auxiliares: verificar_subnet_em_uso, verificar_ip_gateway_em_uso
    #
    # Retorno (stdout):
    #   <subrede_cidr> <gateway_ip> (em caso de sucesso)
    #   "Erro: ..." (em caso de falha)
    #
    # Retorno (exit code):
    #   0 - sucesso (sub-rede e gateway disponíveis encontrados)
    #   1 - erro (não encontrou uma combinação disponível)
    #
    # Exemplo de uso:
    #   resultado=$(encontrar_ip_disponivel "172.19" "16")
    #   if [[ $? -eq 0 ]]; then
    #       subrede=$(echo "$resultado" | cut -d ' ' -f 1)
    #       gateway=$(echo "$resultado" | cut -d ' ' -f 2)
    #       echo "Sub-rede disponível: $subrede"
    #       echo "Gateway disponível: $gateway"
    #   else
    #       echo "Nenhuma sub-rede ou IP de gateway disponível foi encontrado."
    #   fi
    local base_ip="$1"  # Ex: "172.19"
    local mask="$2"     # Ex: "16"
    echo_debug "args: $@"

    local terceiro_octeto=0
    # Testar uma série de sub-redes começando no base_ip
    while [ "$terceiro_octeto" -lt 255 ]; do
        # Construir a sub-rede e o IP do gateway
        subnet="${base_ip}.${terceiro_octeto}.0/${mask}"
        gateway_ip="${base_ip}.${terceiro_octeto}.2"

        # Verificar se a sub-rede ou o gateway já estão em uso
        if ! verificar_subnet_em_uso "$subnet" && ! verificar_ip_gateway_em_uso "$gateway_ip"; then
            echo_debug "return: 0, $subnet $gateway_ip"
            echo "$subnet $gateway_ip"
            return 0  # Retornar a sub-rede e o IP do gateway disponíveis
        fi

        # Incrementar o segundo octeto para tentar o próximo intervalo de IP
        terceiro_octeto=$((terceiro_octeto + 1))
    done

    echo "Erro: Nenhuma sub-rede ou IP de gateway disponível encontrado."
    echo_debug "return: 1"
    return 1
}

function determinar_docker_ipam_config() {
    ##
    # Determina automaticamente uma faixa CIDR e um IP de gateway seguros para uso em redes Docker VPN,
    # validando previamente se há conflitos com redes já existentes.
    #
    # Parâmetros:
    #   $1 (opcional) - Faixa CIDR inicial desejada (ex.: "172.19.0.0/16")
    #   $2 (opcional) - IP do gateway inicial desejado (ex.: "172.19.0.2")
    #
    # Caso não fornecidos parâmetros, a função utiliza por padrão a faixa "172.30.0.0/24"
    # e o gateway como "172.30.0.2".
    #
    # Retorno (stdout):
    #   <subrede_cidr> <gateway_ip> (ex.: "172.20.0.0/16 172.20.0.2")
    #
    # Retorno (exit code):
    #   0 - sucesso na identificação ou determinação de uma sub-rede válida
    #   1 - falha em encontrar uma sub-rede segura e disponível
    #
    # Dependências:
    #   - verificar_ip_gateway_em_uso
    #   - verificar_subnet_em_uso
    #   - encontrar_subrede_disponivel
    #
    # Exemplo:
    #   resultado=$(determinar_docker_ipam_config "172.19.0.0/16" "172.19.0.2")
    #   if [ $? -eq 0 ]; then
    #       echo "Configurar VPN com: $resultado"
    #   else
    #       echo "Falha ao determinar rede VPN."
    #   fi
    ##

    local docker_ipam_subnet="${1:-172.30.0.0/24}"
    local docker_ipam_gateway_ip="${2:-172.30.0.1}"

    local base_ip mask conflito=0

    # Extrair base_ip e mask do CIDR fornecido
    IFS='/' read -r base_network mask <<< "$docker_ipam_subnet"
    IFS='.' read -r o1 o2 o3 o4 <<< "$base_network"
    base_ip="${o1}.${o2}"

    echo_debug "args: $@"
    echo_debug "
      docker_ipam_subnet=$docker_ipam_subnet
      docker_ipam_gateway_ip=$docker_ipam_gateway_ip
      base_ip=$base_ip
      mask=$mask
    "

    # Validação de conflito
    if verificar_ip_gateway_em_uso "$docker_ipam_gateway_ip"; then
        conflito=1
        echo_warning "Gateway IP $docker_ipam_gateway_ip já está em uso."
    fi

    if verificar_subnet_em_uso "$docker_ipam_subnet"; then
        conflito=1
        echo_warning "Sub-rede $docker_ipam_subnet já está em uso por outra rede Docker."
    fi

    # Caso haja conflito, buscar nova faixa CIDR e gateway
    if [ "$conflito" -eq 1 ]; then
        echo_info "Procurando uma nova sub-rede segura..."
        local resultado
        resultado=$(encontrar_subrede_disponivel "${base_ip}.0.0" "$mask" 100)
        if [ $? -eq 0 ]; then
            docker_ipam_subnet=$(echo "$resultado" | awk '{print $1}')
            docker_ipam_gateway_ip=$(echo "$resultado" | awk '{print $2}')
            echo_debug "Nova sub-rede encontrada: $docker_ipam_subnet com gateway $docker_ipam_gateway_ip."
        else
            echo_error "Não foi possível encontrar uma sub-rede ou IP de gateway disponível automaticamente."
            echo_debug "return: 1"
            return 1
        fi
    else
        echo_debug "Sub-rede inicial válida: $docker_ipam_subnet com gateway $docker_ipam_gateway_ip."
    fi

    # Retorno final
    echo_debug "return: 0, $docker_ipam_subnet $docker_ipam_gateway_ip"

    echo "$docker_ipam_subnet $docker_ipam_gateway_ip"
    return 0
}


##############################################################################
### CONVERSÕES ENTRE IP E CIDR ###
##############################################################################
function ip_to_int() {
    # Converte um endereço IP no formato decimal pontuado para um número inteiro.
    #
    # Parâmetros:
    #   $1 - IP no formato 192.168.0.1
    #
    # Retorno:
    #   Número inteiro correspondente ao IP (ex: 3232235521)

    local ip="$1"
    echo_debug "args: $@"

    local a b c d
    IFS=. read -r a b c d <<< "$ip"
    numero=$(( (a << 24) + (b << 16) + (c << 8) + d ))
    echo_debug "return: $numero"
    echo $numero
}

function cidr_to_range() {
    # Converte uma sub-rede CIDR para um intervalo de IPs representado em inteiros.
    #
    # Parâmetros:
    #   $1 - Sub-rede no formato CIDR (ex: 192.168.0.0/24)
    #
    # Retorno:
    #   Dois inteiros: IP inicial e IP final da sub-rede

    local cidr="$1"
    echo_debug "args: $@"

    local ip mask
    IFS=/ read -r ip mask <<< "$cidr"

    local ip_int=$(ip_to_int "$ip")
    local netmask=$(( 0xFFFFFFFF << (32 - mask) & 0xFFFFFFFF ))
    local network=$(( ip_int & netmask ))
    local broadcast=$(( network | ~netmask & 0xFFFFFFFF ))

    echo_debug "return: $network $broadcast"
    echo "$network $broadcast"
}

##############################################################################
### VERIFICAÇÃO DE CONFLITOS COM REDES LOCAIS ###
##############################################################################
function verificar_conflito_interfaces_locais() {
    ##
    # verificar_conflito_interfaces_locais
    #
    # Verifica se a sub-rede especificada entra em conflito com as sub-redes
    # configuradas nas interfaces locais do sistema operacional (host).
    #
    # Esta função percorre todas as rotas de rede visíveis via comando `ip route`,
    # extrai os prefixos CIDR e verifica se há sobreposição com a sub-rede informada.
    #
    # Parâmetros:
    #   $1 (int) - Endereço IP inicial da sub-rede, convertido para inteiro.
    #   $2 (int) - Endereço IP final da sub-rede, convertido para inteiro.
    #
    # Retorno:
    #   stdout - Imprime uma string indicando o conflito, no formato:
    #            "interface_local (<sub-rede>)", se houver conflito.
    #   return 0 - Se **não** houver conflito com nenhuma sub-rede local.
    #   return 1 - Se uma sub-rede local conflita com a sub-rede fornecida.
    #
    # Exemplo de uso:
    # if ! verificar_conflito_interfaces_locais "$subnet_start" "$subnet_end"; then
    #     echo "Nenhum conflito com interfaces locais."
    # else
    #     echo "Conflito detectado com interfaces locais."
    # fi

    local subnet_start="$1"
    local subnet_end="$2"
    echo_debug "args: $@"

    while read -r host_subnet; do
        if [[ "$host_subnet" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+$ ]]; then
            read -r rede_start rede_end <<< "$(cidr_to_range "$host_subnet")"
            if [ "$subnet_start" -le "$rede_end" ] && [ "$subnet_end" -ge "$rede_start" ]; then
                echo_debug "return: 1, interface_local ($host_subnet)"
                echo "interface_local ($host_subnet)"
                return 1
            fi
        fi
    done < <(ip route | grep -Eo '([0-9]+\.){3}[0-9]+/[0-9]+')

    echo_debug "return: 0"
    return 0
}

function verificar_conflito_interfaces_windows() {
    local subnet_start="$1"
    local subnet_end="$2"

    echo_debug "args: $@"

    local resultado cidr iface rede_start rede_end

    resultado=$(
        powershell.exe -Command \
        'Get-NetIPAddress -AddressFamily IPv4 | ForEach-Object { "$($_.IPAddress)/$($_.PrefixLength)|$($_.InterfaceAlias)" }' |
        tr -d '\r'
    )

    while IFS='|' read -r cidr iface; do
        [[ "$cidr" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/[0-9]+$ ]] || continue

        read -r rede_start rede_end <<< "$(cidr_to_range "$cidr")"

        # +1 no final da rede do sistema, e -1 no início da faixa Docker
        if (( subnet_start - 1 <= rede_end && subnet_end + 1 >= rede_start )); then
            echo_debug "return: windows $cidr"
            echo "1, windows $cidr"
            return 1
        fi
    done <<< "$resultado"

    echo_debug "return: 0"
    return 0
}

# powershell.exe -Command "Get-NetIPAddress -AddressFamily IPv4 | Format-Table IPAddress,PrefixLength,InterfaceAlias"

##############################################################################
### GERENCIAMENTO DE SUBREDE E SUGESTÃO AUTOMÁTICA ###
##############################################################################
function verificar_sobreposicao_subrede() {
    ##
    # Verifica se há conflito entre a sub-rede fornecida e interfaces de rede do Docker, host local ou Windows (WSL)
    #
    # Esta função detecta sobreposição de IP entre uma sub-rede fornecida e:
    # - redes Docker criadas no sistema
    # - interfaces locais (via ip route)
    # - interfaces Windows, caso esteja executando em WSL
    #
    # Parâmetros:
    #   $1 - Sub-rede no formato CIDR (ex: 192.168.0.0/24)
    #
    # Retorno:
    #   1 - Se houver conflito (sobreposição de sub-rede)
    #   0 - Se não houver conflito
    #
    # Saída:
    #   Em caso de conflito, imprime no stdout o tipo e a origem do conflito: "docker nome_rede", "local interface_local", "windows <sub-rede>"
    #
    # Exemplo de uso:
    #   if verificar_sobreposicao_subrede "192.168.0.0/24"; then
    #       echo "Nenhuma sobreposição de sub-rede foi detectada."
    #   else
    #       resultado=$(verificar_sobreposicao_subrede "192.168.0.0/24")
    #       tipo=$(echo "$resultado" | awk '{print $1}')
    #       origem=$(echo "$resultado" | cut -d' ' -f2-)
    #       echo "Conflito encontrado com tipo: $tipo - origem: $origem"
    #   fi

    local subnet="$1"
    echo_debug "args: $subnet"

    local tipo_origem=""
    local rede_encontrada=""
    local conflito=0

    read -r subnet_start subnet_end <<< "$(cidr_to_range "$subnet")"

    echo_debug "Verificação sub-rede '$subnet' nas redes Docker"
    while read -r network_id; do
        local nome_rede rede_subnet
        nome_rede=$(docker network inspect --format '{{.Name}}' "$network_id")
        rede_subnet=$(docker network inspect --format '{{if (and .IPAM.Config (index .IPAM.Config 0))}}{{(index .IPAM.Config 0).Subnet}}{{end}}' "$network_id")
        if [ -z "$rede_subnet" ]; then continue; fi

        read -r rede_start rede_end <<< "$(cidr_to_range "$rede_subnet")"

#        echo_debug " docker network inspect --format '{{.Name}}' \"$network_id\""
#        echo_debug " docker network inspect --format '{{if (and .IPAM.Config (index .IPAM.Config 0))}}{{(index .IPAM.Config 0).Subnet}}{{end}}' \"$network_id\""
        echo_debug " verificando rede $nome_rede ($rede_subnet), rede_start=$rede_start, rede_end=$rede_end"

        if [ "$subnet_start" -le "$rede_end" ] && [ "$subnet_end" -ge "$rede_start" ]; then
            tipo_origem="docker"
            rede_encontrada="$nome_rede"
            conflito=1
            echo_debug " conflito detectado, $tipo_origem, $rede_encontrada"
            break
        else
          echo_debug " não há sopreposição, verificando próxima rede"
        fi
    done < <(docker network ls -q)

    if [ $conflito -eq 0 ]; then
        echo_debug "Verificação sub-rede '$subnet' nas interfaces locais do sistema"
        rede_encontrada=$(verificar_conflito_interfaces_locais "$subnet_start" "$subnet_end")
        if [ -n "$rede_encontrada" ]; then
            tipo_origem="local"
            conflito=1
        fi
    fi

    if [ $conflito -eq 0 ] && grep -qi microsoft /proc/version; then
        echo_debug "Verificação sub-rede '$subnet' via PowerShell (Windows, se estiver no WSL)"
        rede_encontrada=$(verificar_conflito_interfaces_windows "$subnet_start" "$subnet_end")
        if [ -n "$rede_encontrada" ]; then
            tipo_origem="windows"
            conflito=1
        fi
    fi

    if [ $conflito -eq 1 ]; then
        echo_debug "Conflito detectado"
        echo_debug "return: 1, $tipo_origem $rede_encontrada"
        echo "$tipo_origem $rede_encontrada"
        return 1
    fi

    echo_debug "Sub-rede '$subnet' disponível."
    echo_debug "return: 0"
    return 0
}

function encontrar_subrede_disponivel() {
    ##
    # Procura por uma sub-rede livre dentro de um intervalo a partir de uma base CIDR.
    #
    # A função adapta-se para diferentes máscaras CIDR (ex: /16, /24, /20), incrementando corretamente os octetos.
    #
    # Parâmetros:
    #   $1 - Base da sub-rede (ex: "192.168.0.0")
    #   $2 - Tamanho do prefixo CIDR (ex: 24)
    #   $3 - Número máximo de sub-redes a testar (ex: 100)
    #
    # Retorno:
    #   0 - Se encontrar sub-rede livre, imprime "<subrede_disponivel> <ip_sugerido>"
    #   1 - Se não encontrar nenhuma sub-rede livre, imprime "<tipo_conflito> <origem_conflito>"
    ##

    local cidr_base="$1"
    local cidr_range="$2"
    local max_subnets="$3"
    echo_debug "args: $@"

    local subnet_disponivel=""
    local ip_sugerido=""
    local tipo=""
    local origem=""

    # Determinar qual octeto incrementar baseado no CIDR
    local increment_octet
    if [ "$cidr_range" -le 8 ]; then
        increment_octet=1
    elif [ "$cidr_range" -le 16 ]; then
        increment_octet=2
    elif [ "$cidr_range" -le 24 ]; then
        increment_octet=3
    else
        increment_octet=4
    fi

    for i in $(seq 0 $((max_subnets - 1))); do
        local subnet
        IFS='.' read -r o1 o2 o3 o4 <<< "$cidr_base"
        case "$increment_octet" in
            1) subnet="$((o1+i)).0.0.0/$cidr_range"; ip_sugerido="$((o1+i)).0.0.2" ;;
            2) subnet="$o1.$((o2+i)).0.0/$cidr_range"; ip_sugerido="$o1.$((o2+i)).0.2" ;;
            3) subnet="$o1.$o2.$((o3+i)).0/$cidr_range"; ip_sugerido="$o1.$o2.$((o3+i)).2" ;;
            4) subnet="$o1.$o2.$o3.$((o4+i*16))/$cidr_range"; ip_sugerido="$o1.$o2.$o3.$((o4+i*16+1))" ;;
        esac

        local resultado_conflito
        resultado_conflito=$(verificar_sobreposicao_subrede "$subnet")

        if [ $? -eq 0 ]; then
            subnet_disponivel="$subnet"
            echo_debug "return: 0, $subnet_disponivel $ip_sugerido"
            echo "$subnet_disponivel $ip_sugerido"
            return 0
        else
            tipo=$(echo "$resultado_conflito" | awk '{print $1}')
            origem=$(echo "$resultado_conflito" | cut -d' ' -f2-)
        fi
    done

    echo "$tipo $origem"
    echo_debug "return: 1, $tipo $origem"
    return 1
}


function sugerir_subrede_disponivel() {
    ##
    # Sugere uma sub-rede livre e um IP de gateway com base em uma faixa inicial.
    #
    # A função gera sub-redes consecutivas automaticamente com base no prefixo CIDR fornecido,
    # adaptando-se para diferentes máscaras (ex.: /16, /24).
    #
    # Parâmetros:
    #   $1 - Base da sub-rede inicial (ex.: "172.19.0.0")
    #   $2 - Prefixo CIDR desejado (ex.: 16 ou 24)
    #   $3 - Número máximo de sub-redes a tentar (ex.: 100)
    #
    # Retorno:
    #   0 - Se encontrar sub-rede livre (saída "<subrede_cidr> <gateway_ip>")
    #   1 - Se não encontrar nenhuma sub-rede livre
    #
    # Exemplo:
    #   sugerir_subrede_disponivel "172.19.0.0" 16 50
    ##

    local base="$1"
    local cidr="$2"
    local max="$3"

    echo_debug "args: $@"

    # Determinar qual octeto incrementar baseado no CIDR
    local increment_octet
    if [ "$cidr" -le 8 ]; then
        increment_octet=1
    elif [ "$cidr" -le 16 ]; then
        increment_octet=2
    elif [ "$cidr" -le 24 ]; then
        increment_octet=3
    else
        increment_octet=4
    fi

    # Loop para testar sub-redes
    for i in $(seq 0 $((max - 1))); do
        local subnet gateway_sugerido

        # Gerar sub-rede dinamicamente conforme máscara CIDR
        IFS='.' read -r o1 o2 o3 o4 <<< "$base"
        case "$increment_octet" in
            1) subnet="$((o1+i)).0.0.0/$cidr"; gateway_sugerido="$((o1+i)).0.0.2" ;;
            2) subnet="$o1.$((o2+i)).0.0/$cidr"; gateway_sugerido="$o1.$((o2+i)).0.2" ;;
            3) subnet="$o1.$o2.$((o3+i)).0/$cidr"; gateway_sugerido="$o1.$o2.$((o3+i)).2" ;;
            4) subnet="$o1.$o2.$o3.$((o4+i*16))/$cidr"; gateway_sugerido="$o1.$o2.$o3.$((o4+i*16+1))" ;;
        esac

        local resultado
        resultado=$(verificar_sobreposicao_subrede "$subnet")

        if [ $? -eq 0 ]; then
            echo_debug "return: 0, $subnet $gateway_sugerido"
            echo "$subnet $gateway_sugerido"
            return 0
        fi
    done

    echo_debug "return: 1, nenhuma sub-rede disponível"
    return 1
}

##############################################################################
# Executa diretamente caso o arquivo seja chamado com argumentos específicos #
##############################################################################

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    # Exemplo: ./docker_network_utils.sh verificar_gateway_em_uso 172.19.0.2
    funcao="$1"
    shift
    if declare -f "$funcao" > /dev/null; then
        "$funcao" "$@"
        exit $?
    else
        echo "Função '$funcao' não encontrada."
        exit 1
    fi
fi


##############################################################################
# Atualiza (ou cria) as variáveis de sub-rede/gateway no .env se:
# - não existirem, OU
# - estiverem em conflito com redes Docker/host/Windows (WSL).
##############################################################################
function ensure_docker_ipam_in_env() {
  local env_file="${PROJECT_ENV_PATH_FILE:-$(pwd)/.env}"

  # Carrega o .env atual (se existir)
  if [[ -f "$env_file" ]]; then
    # shellcheck disable=SC1090
    source "$env_file"
  fi

  # Nome real da rede do Compose: <projeto>_<nome-lógico>
  _compose_network_name() {
    local logical="${1:-suap-network}"
    local proj="${COMPOSE_PROJECT_NAME:-$(basename "$PWD")}"
    printf '%s_%s\n' "$proj" "$logical"
  }

  local logical_net="suap-network"
  local our_net_name
  our_net_name="$(_compose_network_name "$logical_net")"

  # Retorna 0 se a SUBNET estiver em uso por OUTRA rede; 1 se não houver conflito
  _subnet_conflict_excluding_ours() {
    local subnet="$1"
    [[ -z "$subnet" ]] && return 1
    local nid name s gw prj lbl
    # Percorre todas as redes Docker e verifica quem usa a subnet
    while read -r nid; do
      # Coleta dados essenciais; tolera campos vazios
      read -r name s gw prj lbl < <(docker network inspect "$nid" \
        --format '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} {{.Gateway}}{{end}} {{index .Labels "com.docker.compose.project"}} {{index .Labels "com.docker.compose.network"}}' 2>/dev/null || true)

      [[ "$s" != "$subnet" ]] && continue

      # Se for a nossa rede do compose, não é conflito
      if [[ "$name" == "$our_net_name" && "$lbl" == "$logical_net" && "$prj" == "$COMPOSE_PROJECT_NAME" ]]; then
        continue
      fi

      # Qualquer outra rede usando a mesma subnet é conflito
      return 0
    done < <(docker network ls -q 2>/dev/null)
    return 1
  }

  # Retorna 0 se o GATEWAY estiver em uso por OUTRA rede; 1 se não houver conflito
  _gateway_conflict_excluding_ours() {
    local gateway="$1"
    [[ -z "$gateway" ]] && return 1
    local nid name s gw prj lbl
    while read -r nid; do
      read -r name s gw prj lbl < <(docker network inspect "$nid" \
        --format '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} {{.Gateway}}{{end}} {{index .Labels "com.docker.compose.project"}} {{index .Labels "com.docker.compose.network"}}' 2>/dev/null || true)

      [[ "$gw" != "$gateway" ]] && continue

      if [[ "$name" == "$our_net_name" && "$lbl" == "$logical_net" && "$prj" == "$COMPOSE_PROJECT_NAME" ]]; then
        continue
      fi
      return 0
    done < <(docker network ls -q 2>/dev/null)
    return 1
  }

  # Decide se precisa recalcular (ausente ou em conflito COM OUTRAS REDES)
  local need_recalc=false
  if [[ -z "${DOCKER_IPAM_CONFIG_SUBNET:-}" || -z "${DOCKER_IPAM_CONFIG_GATEWAY_IP:-}" ]]; then
    need_recalc=true
  else
    if _subnet_conflict_excluding_ours "${DOCKER_IPAM_CONFIG_SUBNET}"; then
      need_recalc=true
    fi
    if _gateway_conflict_excluding_ours "${DOCKER_IPAM_CONFIG_GATEWAY_IP}"; then
      need_recalc=true
    fi
  fi

  if $need_recalc; then
    echo_warning "Sub-rede Docker ausente ou em conflito com outras redes. Buscando sub-rede livre..."

    local seed_subnet="${DOCKER_IPAM_CONFIG_SUBNET:-172.30.0.0/24}"
    local seed_gw="${DOCKER_IPAM_CONFIG_GATEWAY_IP:-172.30.0.1}"

    # determinar_docker_ipam_config deve imprimir: "<subnet> <gateway>"
    local resultado
    if ! resultado="$(determinar_docker_ipam_config "$seed_subnet" "$seed_gw")"; then
      echo_error "Não foi possível determinar uma sub-rede livre automaticamente."
      return 1
    fi

    local new_subnet new_gw
    new_subnet="$(echo "$resultado" | awk '{print $1}')"
    new_gw="$(echo "$resultado" | awk '{print $2}')"

    if [[ -z "$new_subnet" || -z "$new_gw" ]]; then
      echo_error "A função determinar_docker_ipam_config não retornou valores válidos."
      return 1
    fi

    # Backup e atualização idempotente do .env
    cp "$env_file" "${env_file}.bak.$(date +%s)" 2>/dev/null || true

    if grep -q '^DOCKER_IPAM_CONFIG_SUBNET=' "$env_file"; then
      sed -i "s|^DOCKER_IPAM_CONFIG_SUBNET=.*|DOCKER_IPAM_CONFIG_SUBNET=${new_subnet}|" "$env_file"
    else
      printf '\nDOCKER_IPAM_CONFIG_SUBNET=%s\n' "$new_subnet" >> "$env_file"
    fi

    if grep -q '^DOCKER_IPAM_CONFIG_GATEWAY_IP=' "$env_file"; then
      sed -i "s|^DOCKER_IPAM_CONFIG_GATEWAY_IP=.*|DOCKER_IPAM_CONFIG_GATEWAY_IP=${new_gw}|" "$env_file"
    else
      printf 'DOCKER_IPAM_CONFIG_GATEWAY_IP=%s\n' "$new_gw" >> "$env_file"
    fi

    echo_success "Sub-rede Docker atualizada no .env:
  DOCKER_IPAM_CONFIG_SUBNET=${new_subnet}
  DOCKER_IPAM_CONFIG_GATEWAY_IP=${new_gw}"

    # Recarrega as variáveis para a sessão atual
    # shellcheck disable=SC1090
    source "$env_file"
  fi
}


##############################################################################
# GARANTIR DOCKER_VPN_IP COERENTE COM A SUB-REDE ATUAL (/.env)
# Regras:
# - Para sub-redes /24, usa o mesmo prefixo e escolhe um IP diferente do gateway.
# - Evita .0 e .255; usa, por padrão, o próximo IP após o gateway (ex.: gw .2 -> vpn .3).
# - Atualiza/insere DOCKER_VPN_IP no .env e recarrega o ambiente.
##############################################################################
function ensure_vpn_ip_in_env() {
  local env_file="${PROJECT_ENV_PATH_FILE:-$(pwd)/.env}"
  # Carrega o .env atual (se ainda não carregado)
  if [[ -f "$env_file" ]]; then
    # shellcheck disable=SC1090
    source "$env_file"
  fi

  local subnet="${DOCKER_IPAM_CONFIG_SUBNET:-}"
  local gw="${DOCKER_IPAM_CONFIG_GATEWAY_IP:-}"
  local cur_vpn_ip="${DOCKER_VPN_IP:-}"

  # Só trata /24 para manter simplicidade e robustez
  if [[ "$subnet" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)\.0/24$ ]]; then
    local p1="${BASH_REMATCH[1]}"
    local p2="${BASH_REMATCH[2]}"
    local p3="${BASH_REMATCH[3]}"
    local prefix="${p1}.${p2}.${p3}"

    # Valida IP dentro do /24, evitando .0/.255 e não colidindo com o gateway
    _ip_valido_no_prefix() {
      local ip="$1"
      [[ "$ip" =~ ^${prefix}\.([0-9]+)$ ]] || return 1
      local last="${BASH_REMATCH[1]}"
      (( last >= 2 && last <= 254 )) || return 1
      [[ "$ip" != "$gw" ]] || return 1
      return 0
    }

    # Se DOCKER_VPN_IP atual já for válido no /24, mantém
    if _ip_valido_no_prefix "$cur_vpn_ip"; then
      return 0
    fi

    # Preferência: final .99
    local new_vpn_ip="${prefix}.99"
    if ! _ip_valido_no_prefix "$new_vpn_ip"; then
      # Fallback seguro
      new_vpn_ip="${prefix}.10"
      if ! _ip_valido_no_prefix "$new_vpn_ip"; then
        # Último recurso: próximo após o gateway (se definido), senão .3
        if [[ "$gw" =~ ^${prefix}\.([0-9]+)$ ]]; then
          local gw_last_octet="${BASH_REMATCH[1]}"
          local candidate_octet=$(( gw_last_octet + 1 ))
          (( candidate_octet < 2 )) && candidate_octet=3
          (( candidate_octet > 254 )) && candidate_octet=10
          new_vpn_ip="${prefix}.${candidate_octet}"
        else
          new_vpn_ip="${prefix}.3"
        fi
      fi
    fi

    # Atualiza o .env de forma idempotente
    cp "$env_file" "${env_file}.bak.$(date +%s)" 2>/dev/null || true
    if grep -q '^DOCKER_VPN_IP=' "$env_file"; then
      sed -i "s|^DOCKER_VPN_IP=.*|DOCKER_VPN_IP=${new_vpn_ip}|" "$env_file"
    else
      printf '\nDOCKER_VPN_IP=%s\n' "$new_vpn_ip" >> "$env_file"
    fi
    echo_success "DOCKER_VPN_IP atualizado no .env: ${new_vpn_ip}"

    # Recarrega para a sessão
    # shellcheck disable=SC1090
    source "$env_file"
  else
    echo_warning "A rotina automática de cálculo do DOCKER_VPN_IP está preparada para sub-redes /24.
    Sub-rede atual: '$subnet'. Ajuste manualmente DOCKER_VPN_IP no .env, se necessário."
  fi
}


##############################################################################
# Trata erro "container ... is not connected to the network ..." para um serviço
##############################################################################
function recover_service_disconnected_from_network() {
  local service="$1"

  echo_warning "Detectado serviço '${service}' desconectado da rede do Compose. Aplicando recuperação..."
  ensure_compose_network

  # Remove container existente do serviço (se houver), para forçar recriação limpa
  local cid
  cid=$($COMPOSE ps -q "$service" 2>/dev/null || true)
  if [ -n "$cid" ]; then
    echo_info "Removendo container antigo (${cid}) do serviço '${service}'..."
    docker rm -f "$cid" >/dev/null 2>&1 || true
  fi

  echo_info "Recriando serviço '${service}' com --force-recreate --remove-orphans..."
  $COMPOSE up -d --force-recreate --remove-orphans "$service"
}
##############################################################################
# Nome da rede real no Docker a partir do nome lógico do compose
##############################################################################
function compose_network_name() {
  local logical="${1:-suap-network}"
  local proj="${COMPOSE_PROJECT_NAME:-$(basename "$PWD")}"
  printf '%s_%s\n' "$proj" "$logical"
}

##############################################################################
# Lista, pela rede do Compose, os serviços (Compose) com endpoints ativos
##############################################################################
function services_on_compose_network() {
  local net_name; net_name="$(compose_network_name "suap-network")"
  docker network inspect "$net_name" \
    --format '{{range .Containers}}{{index .Labels "com.docker.compose.service"}} {{end}}' 2>/dev/null \
    | tr ' ' '\n' | sed '/^$/d' | awk '!a[$0]++'
}

##############################################################################
# Extrai lista de IPs (v4) usados na rede do Compose (sem /CIDR)
##############################################################################
list_used_ips_on_network() {
  local net_name="$1"
  docker network inspect "$net_name" \
    --format '{{range .Containers}}{{.IPv4Address}} {{end}}' 2>/dev/null \
    | tr ' ' '\n' | sed -E 's|/.*$||' | sed '/^$/d' | sort -u
}
##############################################################################
# Retorna 0 se o IP estiver em uso na rede; 1 caso contrário
##############################################################################
ip_in_use_on_network() {
  local net_name="$1" ip="$2"
  list_used_ips_on_network "$net_name" | grep -qx "$ip"
}
##############################################################################
# Busca container que está usando um IP específico em uma rede.
# Saída: <container_id> <service_label> <project_label>
##############################################################################
find_container_by_ip_on_network() {
  local net_name="$1" ip="$2"
  docker network inspect "$net_name" --format '{{json .Containers}}' 2>/dev/null \
    | jq -r --arg ip "$ip" '
        to_entries[]
        | select(.value.IPv4Address | startswith($ip + "/"))
        | [.key,
           .value.Name,
           .value.Labels["com.docker.compose.service"],
           .value.Labels["com.docker.compose.project"]] | @tsv
      ' 2>/dev/null
}

##############################################################################
# Acha um IP livre dentro da SUBNET /24, evitando .0/.1/.255 e o gateway
##############################################################################
suggest_free_ip_in_subnet() {
  local subnet="$1" gateway="$2" net_name="$3"
  # Aceita apenas /24 por simplicidade e pelo seu padrão atual
  if [[ ! "$subnet" =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)\.0/24$ ]]; then
    return 1
  fi
  local p1="${BASH_REMATCH[1]}" p2="${BASH_REMATCH[2]}" p3="${BASH_REMATCH[3]}"
  local prefix="${p1}.${p2}.${p3}"

  local gw_oct=1
  if [[ "$gateway" =~ ^${prefix}\.([0-9]+)$ ]]; then
    gw_oct="${BASH_REMATCH[1]}"
  fi

  # Primeiro tenta o endereço imediatamente após o gateway
  local start=$(( gw_oct + 1 )); (( start < 2 )) && start=3
  local cand
  for ((oct=start; oct<=254; ++oct)); do
    cand="${prefix}.${oct}"
    [[ "$cand" == "$gateway" ]] && continue
    if ! ip_in_use_on_network "$net_name" "$cand"; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  return 1
}

##############################################################################
# Garante que a rede exista COM AS LABELS do Compose.
# Se existir sem labels corretas, recria com labels + IPAM do .env.
##############################################################################
function ensure_compose_network() {
  local logical="suap-network"
  local net_name; net_name="$(compose_network_name "$logical")"

  # Se não existe, cria já com labels e (se houver) IPAM
  if ! docker network inspect "$net_name" >/dev/null 2>&1; then
    local subnet="${DOCKER_IPAM_CONFIG_SUBNET:-}"
    local gateway="${DOCKER_IPAM_CONFIG_GATEWAY_IP:-}"

    echo_info "Criando rede '${net_name}' com labels do Compose..."
    if [[ -n "$subnet" && -n "$gateway" ]]; then
      docker network create --driver bridge \
        --subnet "$subnet" \
        --gateway "$gateway" \
        --label "com.docker.compose.project=${COMPOSE_PROJECT_NAME}" \
        --label "com.docker.compose.network=${logical}" \
        "$net_name"
    else
      docker network create --driver bridge \
        --label "com.docker.compose.project=${COMPOSE_PROJECT_NAME}" \
        --label "com.docker.compose.network=${logical}" \
        "$net_name"
    fi
    return 0
  fi

  # Existe: checar labels
  local lbl_project lbl_network
  lbl_project="$(docker network inspect "$net_name" \
    --format '{{index .Labels "com.docker.compose.project"}}' 2>/dev/null || true)"
  lbl_network="$(docker network inspect "$net_name" \
    --format '{{index .Labels "com.docker.compose.network"}}' 2>/dev/null || true)"

  if [[ "$lbl_project" == "$COMPOSE_PROJECT_NAME" && "$lbl_network" == "$logical" ]]; then
    # Já está conforme
    return 0
  fi

  # Existe mas sem labels corretas → recriar com labels (é necessário que não haja endpoints)
  echo_warning "A rede '${net_name}' existe, porém sem labels do Compose. Recriando com labels corretas..."
  if ! docker network rm "$net_name" >/dev/null 2>&1; then
    echo_error "Falha ao remover a rede '${net_name}'. Verificar containers ainda conectados."
    return 1
  fi

  local subnet="${DOCKER_IPAM_CONFIG_SUBNET:-}"
  local gateway="${DOCKER_IPAM_CONFIG_GATEWAY_IP:-}"

  if [[ -n "$subnet" && -n "$gateway" ]]; then
    docker network create --driver bridge \
      --subnet "$subnet" \
      --gateway "$gateway" \
      --label "com.docker.compose.project=${COMPOSE_PROJECT_NAME}" \
      --label "com.docker.compose.network=${logical}" \
      "$net_name"
  else
    docker network create --driver bridge \
      --label "com.docker.compose.project=${COMPOSE_PROJECT_NAME}" \
      --label "com.docker.compose.network=${logical}" \
      "$net_name"
  fi
}

##############################################################################
# Quando 'docker compose up ... vpn' falha removendo a rede por endpoints ativos,
# esta função:
#  - coleta os serviços do projeto conectados à rede,
#  - para e remove esses serviços,
#  - remove e recria a rede,
#  - sobe 'vpn' e re-sobe os serviços que estavam rodando.
##############################################################################
function recover_network_active_endpoints_on_remove() {
  local target_service="${1:-vpn}"
  local net_name; net_name="$(compose_network_name "suap-network")"

  echo_warning "A rede '${net_name}' não pôde ser removida por haver endpoints ativos. Iniciando recuperação..."

  # Lista containers conectados à rede e mapeia para 'service' do compose
  local cids; cids="$(docker network inspect "$net_name" \
              --format '{{range $id, $c := .Containers}}{{$id}} {{end}}' 2>/dev/null)"
  local blockers_services=()
  local running_services=()

  if [[ -n "$cids" ]]; then
    for cid in $cids; do
      # Obtém o nome do serviço do Compose a partir do container (label)
      local svc
      svc="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.service"}}' "$cid" 2>/dev/null || true)"
      [[ -n "$svc" ]] && blockers_services+=("$svc")

      # Marca quais estavam rodando (para re-subir depois)
      local st
      st="$(docker inspect -f '{{.State.Running}}' "$cid" 2>/dev/null || echo false)"
      if [[ "$st" == "true" && -n "$svc" ]]; then
        running_services+=("$svc")
      fi
    done
  fi

  # Remove duplicados preservando ordem
  local uniq_blockers=()
  local seen=""
  for s in "${blockers_services[@]}"; do
    if ! grep -q -w "$s" <<< "$seen"; then
      uniq_blockers+=("$s"); seen+=" $s"
    fi
  done

  local uniq_running=()
  seen=""
  for s in "${running_services[@]}"; do
    if ! grep -q -w "$s" <<< "$seen"; then
      uniq_running+=("$s"); seen+=" $s"
    fi
  done

  # Para e remove os serviços bloqueadores (se existirem)
  if ((${#uniq_blockers[@]})); then
    echo_info "Parando serviços conectados à rede: ${uniq_blockers[*]}"
    $COMPOSE stop "${uniq_blockers[@]}" || true
    echo_info "Removendo containers: ${uniq_blockers[*]}"
    $COMPOSE rm -f "${uniq_blockers[@]}" || true
  fi

  # Tenta remover a rede novamente
  echo_info "Removendo rede '${net_name}'..."
  docker network rm "$net_name" >/dev/null 2>&1 || true

  # Garante recriação da rede
  ensure_compose_network

  # Sobe o serviço alvo (vpn)
  echo_info "Subindo serviço '${target_service}'..."
  $COMPOSE up -d --force-recreate --remove-orphans "$target_service"

  # Re-sobe serviços que estavam rodando (exceto o target, já subido)
  if ((${#uniq_running[@]})); then
    # Filtra o serviço alvo
    local to_restore=()
    for s in "${uniq_running[@]}"; do
      [[ "$s" == "$target_service" ]] && continue
      to_restore+=("$s")
    done
    if ((${#to_restore[@]})); then
      echo_info "Recriando serviços previamente em execução: ${to_restore[*]}"
      $COMPOSE up -d --force-recreate --remove-orphans "${to_restore[@]}"
    fi
  fi
}

##############################################################################
# Recupera rede sem labels do Compose: remove rede e re-executa 'up' do serviço alvo
##############################################################################
function recover_compose_network_label_mismatch() {
  local target_service="$1"
  local net_name; net_name="$(compose_network_name "suap-network")"

  echo_warning "A rede '${net_name}' existe sem as labels do Compose. Recriando rede e tentando novamente..."

  # Descobre quem está conectado à rede e para/remove
  local blockers; blockers=($(services_on_compose_network))
  if [ "${#blockers[@]}" -gt 0 ]; then
    stop_and_rm_services "${blockers[@]}"
  fi

  # Remove a rede; o Compose irá recriá-la no próximo 'up'
  docker network rm "$net_name" >/dev/null 2>&1 || true

  # Tenta novamente subir o serviço alvo; o Compose criará a rede com labels corretas
  echo_info "Recriando serviço '${target_service}' para forçar recriação da rede pelo Compose..."
  $COMPOSE up -d --force-recreate --remove-orphans "$target_service"
}


# Atualiza (ou cria) variável no .env do projeto
update_env_var() {
  local env_file="$1" var="$2" val="$3"
  if grep -q "^${var}=" "$env_file"; then
    sed -i "s|^${var}=.*|${var}=${val}|" "$env_file"
  else
    printf '\n%s=%s\n' "$var" "$val" >> "$env_file"
  fi
}

# Pergunta ao usuário (S/n). Retorna 0 para "sim", 1 para "não".
confirmar() {
  local msg="$1" resp
  echo_warning "$msg"
  read -r -p "[s/N]: " resp
  resp="$(echo "${resp:-N}" | tr '[:lower:]' '[:upper:]')"
  [[ "$resp" == "S" || "$resp" == "SIM" || "$resp" == "Y" || "$resp" == "YES" ]]
}

# Recupera o erro "Address already in use" para serviço que usa IP fixo
recover_address_already_in_use_for_service() {
  local service="$1"                      # ex.: vpn
  local env_file="${PROJECT_ENV_PATH_FILE:-$(pwd)/.env}"
  local logical="suap-network"
  local net_name; net_name="$(compose_network_name "$logical")"

  # Carregar .env
  [[ -f "$env_file" ]] && source "$env_file"

  local subnet="${DOCKER_IPAM_CONFIG_SUBNET:-}"
  local gateway="${DOCKER_IPAM_CONFIG_GATEWAY_IP:-}"
  local vpn_ip="${DOCKER_VPN_IP:-}"

  # IP desejado precisa existir
  if [[ -z "$vpn_ip" ]]; then
    echo_error "DOCKER_VPN_IP não definido no .env."
    return 1
  fi

  # Se o IP já está em uso na rede:
  if ip_in_use_on_network "$net_name" "$vpn_ip"; then
    # Verifica quem está usando
    local line cid name svc_label proj_label
    line="$(find_container_by_ip_on_network "$net_name" "$vpn_ip" | head -n1)"
    if [[ -n "$line" ]]; then
      # shellcheck disable=SC2086
      read -r cid name svc_label proj_label <<<"$line"
      if [[ "$proj_label" == "$COMPOSE_PROJECT_NAME" && "$svc_label" == "$service" ]]; then
        # É um órfão do mesmo serviço/projeto -> remove
        echo_info "Removendo container órfão (${name:-$cid}) que usa ${vpn_ip}..."
        docker rm -f "$cid" >/dev/null 2>&1 || true
      else
        # Outro serviço/projeto: sugerir mudar o IP
        local new_ip
        new_ip="$(suggest_free_ip_in_subnet "$subnet" "$gateway" "$net_name")"
        if [[ -z "$new_ip" ]]; then
          echo_error "Não foi possível sugerir um IP livre na sub-rede ${subnet}."
          return 1
        fi
        echo_warning "O IP ${vpn_ip} já está em uso por '${name:-$cid}' (service='${svc_label:-?}', project='${proj_label:-?}')."
        if confirmar "Deseja atualizar DOCKER_VPN_IP para ${new_ip} e continuar?"; then
          cp "$env_file" "${env_file}.bak.$(date +%s)" 2>/dev/null || true
          update_env_var "$env_file" "DOCKER_VPN_IP" "$new_ip"
          echo_success "DOCKER_VPN_IP atualizado no .env: ${new_ip}"
          # Recarrega
          # shellcheck disable=SC1090
          source "$env_file"
        else
          echo_error "Operação cancelada pelo usuário. Ajuste DOCKER_VPN_IP e tente novamente."
          return 1
        fi
      fi
    else
      # IP marcado como "em uso", mas sem metadados (caso raro). Sugerir troca.
      local new_ip
      new_ip="$(suggest_free_ip_in_subnet "$subnet" "$gateway" "$net_name")"
      if [[ -z "$new_ip" ]]; then
        echo_error "Não foi possível sugerir um IP livre na sub-rede ${subnet}."
        return 1
      fi
      if confirmar "O IP ${vpn_ip} aparenta estar ocupado. Atualizar para ${new_ip} e continuar?"; then
        cp "$env_file" "${env_file}.bak.$(date +%s)" 2>/dev/null || true
        update_env_var "$env_file" "DOCKER_VPN_IP" "$new_ip"
        echo_success "DOCKER_VPN_IP atualizado no .env: ${new_ip}"
        source "$env_file"
      else
        echo_error "Operação cancelada pelo usuário. Ajuste DOCKER_VPN_IP e tente novamente."
        return 1
      fi
    fi
  fi

  # Se chegou aqui, o IP está liberado (ou órfão removido / IP alterado).
  return 0
}
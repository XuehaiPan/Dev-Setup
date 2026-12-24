#!/usr/bin/env bash

# Colors
RESET="\033[0m"
BOLD="\033[1m"
RED="\033[31m"
GREEN="\033[32m"
YELLOW="\033[33m"
BLUE="\033[34m"
WHITE="\033[37m"

if [[ -z "${BASH_VERSION}" ]]; then
    echo -e "${BOLD}${RED}ERROR: ${WHITE}Please run this script using ${GREEN}bash${WHITE}, not ${YELLOW}sh or other shells${WHITE}.${RESET}" >&2
    exit 1
fi

# Options
function boolify() {
    local value="${1:-}"
    if [[ -z "${value}" || "${value}" =~ (0|no|No|NO|false|False|FALSE|off|Off|OFF) ]]; then
        echo ""
    elif [[ "${value}" =~ (1|yes|Yes|YES|true|True|TRUE|on|On|ON) ]]; then
        echo true
    else
        echo -e "${BOLD}${YELLOW}Warning: Unknown boolean value: '${value}'.${RESET}" >&2
        echo ""
    fi
}

export SET_MIRRORS="$(boolify "${SET_MIRRORS:-false}")"
export FORCE_PER_USER_HOMEBREW="$(boolify "${FORCE_PER_USER_HOMEBREW:-false}")"
export NONINTERACTIVE="$(boolify "${NONINTERACTIVE:-false}")"
export DEBIAN_FRONTEND=noninteractive

# Set USER
export USER="${USER:-"$(whoami)"}"

# Set configuration backup directory
if [[ -z "${DEV_SETUP_BACKUP_DIR}" ]]; then
    DEV_SETUP_BACKUP_DIR="${HOME}/.dotfiles/backups/$(date +"%Y-%m-%d-%T")"
fi
mkdir -p "${DEV_SETUP_BACKUP_DIR}/.dotfiles"
ln -sfn "$(basename "${DEV_SETUP_BACKUP_DIR}")" "${HOME}/.dotfiles/backups/latest"
chmod 755 "${HOME}/.dotfiles"

# Set temporary directory
TMP_DIR="$(mktemp -d -t dev-setup.XXXXXX)"
ln -sfn "${TMP_DIR}" "${DEV_SETUP_BACKUP_DIR}/tmp"
trap 'rm -rf "${TMP_DIR}" "${DEV_SETUP_BACKUP_DIR}/tmp"' EXIT

# Check if in WSL
IN_WSL=''
if [[ -n "${WSL_DISTRO_NAME}" ]] || (uname -r | grep -qiF 'microsoft'); then
    IN_WSL=true
fi

# Set default Conda installation directory
CONDA_DIR=''
CONDA_BASE_PREFIX=''
if [[ -d "${HOME}/Miniforge3" || -L "${HOME}/Miniforge3" ]]; then
    CONDA_BASE_PREFIX="${HOME}/Miniforge3"
elif [[ -d "${HOME}/miniforge3" || -L "${HOME}/miniforge3" ]]; then
    CONDA_BASE_PREFIX="${HOME}/miniforge3"
elif [[ -d "${HOME}/Miniconda3" || -L "${HOME}/Miniconda3" ]]; then
    CONDA_BASE_PREFIX="${HOME}/Miniconda3"
elif [[ -d "${HOME}/miniconda3" || -L "${HOME}/miniconda3" ]]; then
    CONDA_BASE_PREFIX="${HOME}/miniconda3"
elif [[ -d "${HOME}/Anaconda3" || -L "${HOME}/Anaconda3" ]]; then
    CONDA_BASE_PREFIX="${HOME}/Anaconda3"
elif [[ -d "${HOME}/anaconda3" || -L "${HOME}/anaconda3" ]]; then
    CONDA_BASE_PREFIX="${HOME}/anaconda3"
fi
if [[ -z "${CONDA_BASE_PREFIX}" ]]; then
    CONDA_BASE_PREFIX="${HOME}/Miniforge3"
fi
if [[ "${CONDA_BASE_PREFIX/#"${HOME}"\//}" == "${CONDA_BASE_PREFIX}" ]]; then
    CONDA_DIR="${CONDA_BASE_PREFIX}"
else
    CONDA_DIR="\${HOME}/${CONDA_BASE_PREFIX/#"${HOME}"\//}"
fi

# Common functions
function exec_cmd() {
    if [[ -x "/usr/bin/awk" ]]; then
        printf "%s" "$@" | /usr/bin/awk \
            'BEGIN {
                RESET = "\033[0m";
                BOLD = "\033[1m";
                UNDERLINE = "\033[4m";
                UNDERLINEOFF = "\033[24m";
                RED = "\033[31m";
                GREEN = "\033[32m";
                YELLOW = "\033[33m";
                WHITE = "\033[37m";
                GRAY = "\033[90m";
                IDENTIFIER = "[_a-zA-Z][_a-zA-Z0-9]*";
                idx = 0;
                in_string = 0;
                double_quoted = 1;
                printf("%s$", RESET BOLD WHITE);
            }
            {
                for (i = 1; i <= NF; ++i) {
                    style = WHITE;
                    post_style = WHITE;
                    if (!in_string) {
                        if ($i ~ /^-/)
                            style = YELLOW;
                        else if ($i ~ /(^|\/)sudo$/ && idx == 0) {
                            style = UNDERLINE GREEN;
                            post_style = UNDERLINEOFF WHITE;
                        }
                        else if ($i ~ "^" IDENTIFIER "=" && idx == 0) {
                            style = GRAY;
                            '"if (\$i ~ \"^\" IDENTIFIER \"=[\\\"']\") {"'
                                in_string = 1;
                                double_quoted = ($i ~ "^" IDENTIFIER "=\"");
                            }
                        }
                        else if ($i ~ /^[12&]?>>?/ || $i == "\\")
                            style = RED;
                        else {
                            ++idx;
                            '"if (\$i ~ /^[\"']/) {"'
                                in_string = 1;
                                double_quoted = ($i ~ /^"/);
                            }
                            if (idx == 1)
                                style = GREEN;
                        }
                    }
                    if (in_string) {
                        if (style == WHITE)
                            style = "";
                        post_style = "";
                        '"if ((double_quoted && \$i ~ /\";?\$/ && \$i !~ /\\\\\";?\$/) || (!double_quoted && \$i ~ /';?\$/))"'
                            in_string = 0;
                    }
                    if (($i ~ /;$/ && $i !~ /\\;$/) || $i == "|" || $i == "||" || $i == "&&") {
                        if (!in_string) {
                            idx = 0;
                            if ($i !~ /;$/)
                                style = RED;
                        }
                    }
                    if ($i ~ /;$/ && $i !~ /\\;$/)
                        printf(" %s%s%s;%s", style, substr($i, 1, length($i) - 1), (in_string ? WHITE : RED), post_style);
                    else
                        printf(" %s%s%s", style, $i, post_style);
                    if ($i == "\\")
                        printf("\n\t");
                }
            }
            END {
                printf("%s\n", RESET);
            }' >&2 || true
    else
        echo "\$ $*" >&2 || true
    fi
    # Return failures outside `eval` so `bash -c` preserves the EXIT handler's function context.
    eval "$@" || return "$?"
}

unset HAVE_SUDO_ACCESS

function have_sudo_access() {
    if [[ "${EUID:-"${UID}"}" -eq 0 ]]; then
        return 0
    fi

    if [[ ! -x "/usr/bin/sudo" ]]; then
        return 1
    fi

    local -a sudo_cmd=("/usr/bin/sudo")
    if [[ -n "${SUDO_ASKPASS-}" ]]; then
        sudo_cmd+=("-A")
    fi
    if [[ -n "${NONINTERACTIVE-}" ]]; then
        sudo_cmd+=("-n")
    fi

    if [[ -z "${HAVE_SUDO_ACCESS-}" ]]; then
        echo -e "${BOLD}${BLUE}==> ${WHITE}Checking sudo access (press ${YELLOW}Ctrl+C${WHITE} to run as normal user).${RESET}" >&2
        # Probe the command itself because `sudo -v` can require a password with `NOPASSWD`.
        exec_cmd "${sudo_cmd[*]} /bin/mkdir -p /"
        HAVE_SUDO_ACCESS="$?"
    fi

    return "${HAVE_SUDO_ACCESS}"
}

function backup_dotfiles() {
    local file original_file
    for file in "$@"; do
        if [[ -f "${file}" || -d "${file}" ]]; then
            if [[ -L "${file}" ]]; then
                original_file="$(realpath "${file}")"
                rm -f "${file}"
                cp -rf "${original_file}" "${file}"
            fi
            cp -rf "${file}" "${DEV_SETUP_BACKUP_DIR}/${file}"
        fi
    done
}

function wget() {
    command wget --no-verbose --timeout=300 --show-progress --progress=bar:force:noscroll "$@"
}

function curl() {
    command curl --fail --show-error --location --max-time 300 --retry 3 "$@"
}

function wait_for() {
    local MESSAGE="$2" TIME="$1" t s="s"
    echo "${MESSAGE}" >&2
    echo -ne "\033[?25l" >&2
    for ((t = TIME; t > 0; --t)); do
        ((t > 1)) || s=""
        echo -ne "Wait for ${t} second${s}.\033[K\r" >&2
        sleep 1
    done
    echo -ne "\033[K\033[?25h" >&2
}

function get_latest_version() {
    # Usage: get_latest_version repo [timeout]
    local repo="$1" version
    # Callers interpolate the tag into download commands evaluated by `exec_cmd`.
    local version_pattern='^v?[0-9]+(\.[0-9]+)+$'
    local url="https://api.github.com/repos/${repo}/releases/latest"
    local timeout="${2:-150}" elapsed=0 interval=0

    echo "Checking latest version of ${repo}..." >&2
    # Encode control characters before Bash can strip them from the tag.
    if [[ -x "$(command -v gh)" ]] &&
        version="$(
            gh release list --repo="${repo}" --limit=1 --json tagName \
                --jq '.[].tagName | @uri' 2>/dev/null
        )" &&
        [[ "${version}" =~ ${version_pattern} ]]; then
        echo "${version}"
        return 0
    fi

    if [[ ! -x "$(command -v jq)" ]]; then
        echo "Cannot check releases for ${repo} without \`jq\`." >&2
        return 1
    fi

    # Always make the first request, even when the retry timeout is zero.
    while ((interval == 0 || elapsed < timeout)); do
        if ((interval == 0)); then
            interval=1
        else
            wait_for "${interval}" "Failed to find latest release of ${repo}."
            elapsed="$((elapsed + interval))"
            interval="$((interval * 2))"
            echo "Retrying..." >&2
        fi

        if version="$(
            set -o pipefail
            curl --silent --connect-timeout 10 "${url}" |
                jq -ers 'select(length == 1) | .[0].tag_name | strings | @uri'
        )" && [[ "${version}" =~ ${version_pattern} ]]; then
            echo "${version}"
            return 0
        fi
    done

    echo "Failed to find a valid release tag for ${repo}." >&2
    return 1
}

function check_binary() {
    local cmd="$1" opt required="${2#v}" version
    for opt in "--version" "-v" "-V"; do
        if version="$("${cmd}" "${opt}" 2>&1)" && [[ "${version}" == *"${required}"* ]]; then
            return 0
        fi
    done
    return 1
}

if have_sudo_access; then
    # Install sudo command
    if [[ "${EUID:-"${UID}"}" -eq 0 && ! -x "/usr/bin/sudo" ]]; then
        exec_cmd 'apt-get update && apt-get install sudo --yes'
    fi

    PACKAGE_SUDO="sudo"
    if [[ -n "${NONINTERACTIVE}" ]]; then
        PACKAGE_SUDO='sudo -n DEBIAN_FRONTEND=noninteractive'
    fi

    # Install and upgrade ca-certificates
    exec_cmd "${PACKAGE_SUDO} apt-get update" || exit 1
    exec_cmd "${PACKAGE_SUDO} apt-get install ca-certificates --yes" || exit 1
    exec_cmd "${PACKAGE_SUDO} apt-get install --only-upgrade ca-certificates --yes" || exit 1

    # Setup APT sources
    if [[ -n "${SET_MIRRORS}" ]]; then
        while read -r sources_list; do
            unbackup=true
            while read -r url target_url; do
                if grep -qF "${url}" "${sources_list}"; then
                    if [[ -n "${unbackup}" ]]; then
                        exec_cmd "sudo cp -f \"${sources_list}\" \"${sources_list}.save\""
                        unbackup=''
                    fi
                    exec_cmd "sudo sed -i 's|${url}|${target_url}|g' ${sources_list}"
                fi
            done <<EOS
         //cn.archive.ubuntu.com        //mirrors.cernet.edu.cn
         //archive.ubuntu.com           //mirrors.cernet.edu.cn
         //ports.ubuntu.com             //mirrors.cernet.edu.cn
         //security.ubuntu.com          //mirrors.cernet.edu.cn
         //packages.linuxmint.com       //mirrors.cernet.edu.cn/linuxmint
    http://mirrors.cernet.edu.cn  https://mirrors.cernet.edu.cn
EOS
        done < <(find -L /etc/apt -type f '(' -name '*.list' -o -name '*.sources' ')')
    fi

    exec_cmd "${PACKAGE_SUDO} apt-get update"

    exec_cmd "${PACKAGE_SUDO} apt-get install locales locales-all --yes"
    exec_cmd 'sudo localedef -i en_US -f ISO-8859-1 en_US' || true
    exec_cmd 'sudo localedef -i en_US -f UTF-8 en_US.UTF-8' || true
    exec_cmd 'sudo localedef -i C -f ANSI_X3.4-1968 C' || true
    exec_cmd 'sudo localedef -i C -f UTF-8 C.UTF-8' || true

    exec_cmd "${PACKAGE_SUDO} apt-get install software-properties-common apt-transport-https gpg wget --yes"
    exec_cmd 'sudo add-apt-repository ppa:graphics-drivers/ppa --yes'

    # Install Microsoft signing key and setup VS Code repository
    if [[ ! -f /usr/share/keyrings/microsoft.gpg ]]; then
        exec_cmd 'wget -qO- https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor | sudo tee /usr/share/keyrings/microsoft.gpg 1>/dev/null'
        exec_cmd 'sudo chmod 644 /usr/share/keyrings/microsoft.gpg'
    fi

    # Create VS Code sources file if it doesn't exist or is outdated
    VSCODE_SOURCES="/etc/apt/sources.list.d/vscode.sources"
    if ! grep -qF 'packages.microsoft.com/repos/code' /etc/apt/sources.list; then
        if [[ -f "${VSCODE_SOURCES}" ]]; then
            exec_cmd "sudo cp -f \"${VSCODE_SOURCES}\" \"${VSCODE_SOURCES}.save\""
        fi
        # Remove old .list format if exists
        if [[ -f /etc/apt/sources.list.d/vscode.list ]]; then
            exec_cmd "sudo cp -f /etc/apt/sources.list.d/vscode.list /etc/apt/sources.list.d/vscode.list.save"
            exec_cmd 'sudo rm -f /etc/apt/sources.list.d/vscode.list'
        fi
        exec_cmd 'printf "%s\n" \
            "Types: deb" \
            "URIs: https://packages.microsoft.com/repos/code" \
            "Suites: stable" \
            "Components: main" \
            "Architectures: amd64,arm64,armhf" \
            "Signed-By: /usr/share/keyrings/microsoft.gpg"'" | sudo tee \"${VSCODE_SOURCES}\""
    fi

    # Install Google Chrome signing key and setup repository
    exec_cmd 'wget -qO - https://dl.google.com/linux/linux_signing_key.pub | sudo tee /etc/apt/trusted.gpg.d/google.asc 1>/dev/null'
    if [[ "$(uname -m)" == "x86_64" ]] && ! grep -qF 'dl.google.com/linux/chrome/deb' /etc/apt/sources.list; then
        if [[ -f /etc/apt/sources.list.d/google-chrome.list ]]; then
            exec_cmd "sudo cp -f /etc/apt/sources.list.d/google-chrome.list /etc/apt/sources.list.d/google-chrome.list.save"
        fi
        exec_cmd 'echo "deb [arch=amd64] https://dl.google.com/linux/chrome/deb stable main" | sudo tee /etc/apt/sources.list.d/google-chrome.list'
    fi

    # Install Node.js signing key and setup repository
    exec_cmd 'wget -qO - https://deb.nodesource.com/setup_lts.x | sudo -E bash -'

    # Install and setup shells
    exec_cmd "${PACKAGE_SUDO} apt-get install zsh --yes"

    if ! grep -qF '/usr/bin/zsh' /etc/shells; then
        exec_cmd 'echo "/usr/bin/zsh" | sudo tee -a /etc/shells'
    fi

    # Install packages
    ARCH="amd64"
    if [[ "$(uname -m)" == "aarch64" || "$(uname -m)" == "arm64" ]]; then
        ARCH="arm64"
    fi
    exec_cmd "${PACKAGE_SUDO} apt-get install bash-completion curl git git-lfs jq vim tmux --yes"
    exec_cmd "${PACKAGE_SUDO} apt-get install ranger file less unzip highlight shellcheck git-extras --yes --no-install-recommends"
    if [[ -n "$(apt-cache search '^gh$' --names-only)" ]]; then
        exec_cmd "${PACKAGE_SUDO} apt-get install gh --yes"
    fi
    if [[ -n "$(apt-cache search '^eza$' --names-only)" ]]; then
        exec_cmd "${PACKAGE_SUDO} apt-get install eza --yes"
    fi
    if [[ -n "$(apt-cache search '^fd-find$' --names-only)" ]]; then
        exec_cmd "${PACKAGE_SUDO} apt-get install fd-find --yes"
    fi
    if [[ "$?" -ne 0 || -z "$(apt-cache search '^fd-find$' --names-only)" ]]; then
        LATEST_FD_VERSION="$(get_latest_version "sharkdp/fd")"
        if [[ -n "${LATEST_FD_VERSION}" ]] && ! check_binary fd "${LATEST_FD_VERSION}" && ! check_binary fdfind "${LATEST_FD_VERSION}"; then
            exec_cmd "wget -N -P \"${TMP_DIR}\" https://github.com/sharkdp/fd/releases/download/${LATEST_FD_VERSION}/fd_${LATEST_FD_VERSION#v}_${ARCH}.deb"
            exec_cmd "${PACKAGE_SUDO} dpkg -i \"${TMP_DIR}/fd_${LATEST_FD_VERSION#v}_${ARCH}.deb\""
        fi
    fi
    if [[ -n "$(apt-cache search '^bat$' --names-only)" ]]; then
        exec_cmd "${PACKAGE_SUDO} apt-get install bat --yes"
    fi
    if [[ "$?" -ne 0 || -z "$(apt-cache search '^bat$' --names-only)" ]]; then
        LATEST_BAT_VERSION="$(get_latest_version "sharkdp/bat")"
        if [[ -n "${LATEST_BAT_VERSION}" ]] && ! check_binary bat "${LATEST_BAT_VERSION}" && ! check_binary batcat "${LATEST_BAT_VERSION}"; then
            exec_cmd "wget -N -P \"${TMP_DIR}\" https://github.com/sharkdp/bat/releases/download/${LATEST_BAT_VERSION}/bat_${LATEST_BAT_VERSION#v}_${ARCH}.deb"
            exec_cmd "${PACKAGE_SUDO} dpkg -i \"${TMP_DIR}/bat_${LATEST_BAT_VERSION#v}_${ARCH}.deb\""
        fi
    fi
    if [[ -n "$(apt-cache search '^ripgrep$' --names-only)" ]]; then
        exec_cmd "${PACKAGE_SUDO} apt-get install ripgrep --yes"
    fi
    if [[ "$?" -ne 0 || -z "$(apt-cache search '^ripgrep$' --names-only)" ]]; then
        LATEST_RIPGREP_VERSION="$(get_latest_version "BurntSushi/ripgrep")"
        if [[ -n "${LATEST_RIPGREP_VERSION}" ]] && ! check_binary ripgrep "${LATEST_RIPGREP_VERSION}"; then
            exec_cmd "wget -N -P \"${TMP_DIR}\" https://github.com/BurntSushi/ripgrep/releases/download/${LATEST_RIPGREP_VERSION}/ripgrep_${LATEST_RIPGREP_VERSION}_${ARCH}.deb"
            exec_cmd "${PACKAGE_SUDO} dpkg -i \"${TMP_DIR}/ripgrep_${LATEST_RIPGREP_VERSION}_${ARCH}.deb\""
        fi
    fi
    LATEST_SHFMT_VERSION="$(get_latest_version "mvdan/sh")"
    if [[ ! -d "/usr/local/bin" ]]; then
        exec_cmd 'sudo mkdir -p "/usr/local/bin"'
    fi
    if [[ -n "${LATEST_SHFMT_VERSION}" ]] && ! check_binary shfmt "${LATEST_SHFMT_VERSION}"; then
        exec_cmd "wget -N -P \"${TMP_DIR}\" https://github.com/mvdan/sh/releases/download/${LATEST_SHFMT_VERSION}/shfmt_${LATEST_SHFMT_VERSION}_linux_${ARCH}"
        exec_cmd "sudo mv -f \"${TMP_DIR}/shfmt_${LATEST_SHFMT_VERSION}_linux_${ARCH}\" /usr/local/bin/shfmt"
        exec_cmd 'sudo chmod 755 /usr/local/bin/shfmt'
        exec_cmd 'sudo chown root:root /usr/local/bin/shfmt'
    fi
    if [[ -n "$(apt-cache search '^git-delta$' --names-only)" ]]; then
        exec_cmd "${PACKAGE_SUDO} apt-get install git-delta --yes"
    fi
    exec_cmd "wget -N -P \"${TMP_DIR}\" https://github.com/so-fancy/diff-so-fancy/releases/latest/download/diff-so-fancy"
    exec_cmd "sudo mv -f \"${TMP_DIR}/diff-so-fancy\" /usr/local/bin/diff-so-fancy"
    exec_cmd 'sudo chmod 755 /usr/local/bin/diff-so-fancy'
    exec_cmd 'sudo chown root:root /usr/local/bin/diff-so-fancy'
    exec_cmd "${PACKAGE_SUDO} apt-get install htop ssh net-tools atool tree colordiff xclip fontconfig --yes"
    exec_cmd "${PACKAGE_SUDO} apt-get install make cmake build-essential gcc g++ gdb --yes"
    exec_cmd "${PACKAGE_SUDO} apt-get install clang clang-format llvm lldb --yes"
    exec_cmd "${PACKAGE_SUDO} apt-get install ruby-full perl libssl-dev libreadline-dev libyaml-dev zlib1g-dev --yes"
    exec_cmd "${PACKAGE_SUDO} apt-get autoremove --purge --yes"
    exec_cmd "${PACKAGE_SUDO} apt-get autoclean"
fi

# Change the login shell to Zsh
if [[ "$(basename "${SHELL}")" != "zsh" ]]; then
    CHSH="chsh"
    if have_sudo_access; then
        CHSH="sudo chsh"
    fi
    if [[ -z "${NONINTERACTIVE}" || "${CHSH}" == "sudo "* ]]; then
        if grep -qF '/usr/bin/zsh' /etc/shells; then
            exec_cmd "${CHSH} --shell /usr/bin/zsh ${USER}"
        elif grep -qF '/bin/zsh' /etc/shells; then
            exec_cmd "${CHSH} --shell /bin/zsh ${USER}"
        fi
    fi
fi

exec_cmd 'cd "${HOME}"'

# Configurations for Git
export GIT_HTTP_LOW_SPEED_LIMIT=0
export GIT_HTTP_LOW_SPEED_TIME=999999

backup_dotfiles .gitconfig .dotfiles/.gitconfig

git config --global core.compression -1
git config --global core.excludesfile '~/.gitignore_global'
git config --global core.eol lf
git config --global core.autocrlf false
git config --global core.editor vim
git config --global diff.tool vimdiff
git config --global diff.guitool gvimdiff
git config --global diff.algorithm histogram
git config --global difftool.prompt false
git config --global merge.tool vimdiff
git config --global merge.guitool gvimdiff
git config --global mergetool.prompt false
git config --global http.postBuffer 524288000
git config --global init.defaultBranch main
git config --global pull.ff only
git config --global fetch.prune true
git config --global fetch.parallel 0
git config --global submodule.recurse true
git config --global submodule.fetchJobs 0
git config --global filter.lfs.clean 'git-lfs clean -- %f'
git config --global filter.lfs.smudge 'git-lfs smudge -- %f'
git config --global filter.lfs.process 'git-lfs filter-process'
git config --global filter.lfs.required true
git config --global alias.list-ignored '!f() { cd -- "${GIT_PREFIX:-.}" || return; [ "$#" -gt 0 ] || set -- .; files="$(git ls-files -v --full-name -- "$@" && git status --ignored --porcelain -- "$@")" || return; printf "%s\n" "${files}" | sed -En "s/^([a-z]|!!) //p"; }; f'
git config --global alias.config-push-remote '!f() { [ "$#" -le 1 ] || { echo "usage: git config-push-remote [branch]" >&2; return 2; }; branch="${1:-"$(git branch --show-current)"}" || return; [ -n "${branch}" ] || { echo "Specify a branch in detached HEAD state." >&2; return 1; }; git config "branch.${branch}.remote" upstream && git config "branch.${branch}.pushremote" origin; }; f'
git config --global alias.diff-remote 'diff @{upstream}'
git config --global alias.diff-push-remote '! cd -- "$(git rev-parse --show-toplevel)"; GIT_BRANCH="$(git branch --show-current)"; GIT_PUSH_REMOTE="$(git config --default "$(git config --default origin --get branch."${GIT_BRANCH}".remote)" --get branch."${GIT_BRANCH}".pushremote)"; GIT_PUSH_REF="$(git rev-parse --abbrev-ref @{push} 2>/dev/null || echo "${GIT_PUSH_REMOTE}/${GIT_BRANCH}")"; git diff "${GIT_PUSH_REF}"'
git config --global alias.sync-remote '!f() { [ "$#" -le 1 ] || { echo "usage: git sync-remote [branch]" >&2; return 2; }; git status --porcelain || return; current="$(git branch --show-current)" || return; [ -n "${current}" ] || { echo "Switch to a branch before syncing." >&2; return 1; }; branch="${1:-${current}}"; remote=origin; git remote get-url upstream >/dev/null 2>&1 && remote=upstream; if [ "${current}" != "${branch}" ]; then git show-ref --verify --quiet "refs/heads/${current}" || { echo "Cannot switch away from an unborn branch." >&2; return 1; }; git switch -- "${branch}"; fi && git fetch --all --tags --prune --force --jobs=16 && target="$(git show-ref --verify --hash "refs/remotes/${remote}/${branch}")" && git merge --ff-only -- "${target}" && { [ "${remote}" = origin ] || git push -- origin "refs/heads/${branch}:refs/heads/${branch}"; }; result="$?"; if [ "$(git branch --show-current)" != "${current}" ]; then git switch -- "${current}" || return; fi; return "${result}"; }; f'
git config --global alias.add-non-eolws-changes '!f() { patch="$(mktemp)" || return; cleanup() { rm -f -- "${patch}"; }; trap cleanup EXIT; trap "exit 1" HUP INT TERM; git -C "${GIT_PREFIX:-.}" diff --no-relative --no-color --unified=0 --ignore-submodules=all --ignore-space-at-eol -- "$@" >"${patch}" && git apply --cached --allow-empty --unidiff-zero --ignore-space-change --whitespace=nowarn -- "${patch}"; }; f'
git config --global alias.save '!f() { message="$*"; message="${message#"${message%%[![:space:]]*}"}"; case "${message}" in "") message="wip" ;; wip:*|WIP:*|\[wip\]*|\[WIP\]*) ;; *) message="wip: ${message}" ;; esac; git add --all || return; git diff --cached --quiet; result="$?"; [ "${result}" -eq 1 ] || return "${result}"; git commit -m "${message}"; }; f'
git config --global color.ui true
if [[ -x "$(command -v delta)" ]]; then
    git config --global core.pager delta
    git config --global interactive.diffFilter 'delta --color-only'
    git config --global delta.navigate true
    git config --global delta.dark true
    git config --global delta.line-numbers true
elif [[ -x "$(command -v diff-so-fancy)" ]]; then
    git config --global core.pager 'diff-so-fancy | less --tabs=4 -RFX'
    git config --global interactive.diffFilter 'diff-so-fancy --patch'
    git config --global color.diff-highlight.oldNormal 'red bold'
    git config --global color.diff-highlight.oldHighlight 'red bold 52'
    git config --global color.diff-highlight.newNormal 'green bold'
    git config --global color.diff-highlight.newHighlight 'green bold 22'
    git config --global color.diff.meta 'yellow'
    git config --global color.diff.frag 'magenta bold'
    git config --global color.diff.func '146 bold'
    git config --global color.diff.commit 'yellow bold'
    git config --global color.diff.old 'red bold'
    git config --global color.diff.new 'green bold'
    git config --global color.diff.whitespace 'red reverse'
fi

mv -f .gitconfig .dotfiles/.gitconfig
ln -sf .dotfiles/.gitconfig .
chmod 644 .dotfiles/.gitconfig

# Install and setup Homebrew
exec_cmd 'export HOMEBREW_DOWNLOAD_CONCURRENCY="auto"'
exec_cmd 'export HOMEBREW_FORCE_VENDOR_RUBY=true'
exec_cmd 'export HOMEBREW_NO_ASK=true'
exec_cmd 'export HOMEBREW_NO_ANALYTICS=true'
exec_cmd 'export HOMEBREW_NO_AUTOREMOVE=true'
if [[ -n "${SET_MIRRORS}" ]]; then
    exec_cmd 'export HOMEBREW_BREW_GIT_REMOTE="https://mirrors.cernet.edu.cn/homebrew/brew.git"'
    exec_cmd 'export HOMEBREW_CORE_GIT_REMOTE="https://mirrors.cernet.edu.cn/homebrew/homebrew-core.git"'
    exec_cmd 'export HOMEBREW_API_DOMAIN="https://mirrors.cernet.edu.cn/homebrew-bottles/api"'
    exec_cmd 'export HOMEBREW_BOTTLE_DOMAIN="https://mirrors.cernet.edu.cn/homebrew-bottles"'
    exec_cmd 'export HOMEBREW_PIP_INDEX_URL="https://mirrors.cernet.edu.cn/pypi/web/simple"'
fi
if [[ ! -x "$(command -v brew)" ]]; then
    HOMEBREW_PREFIX="/home/linuxbrew/.linuxbrew"
    if (
        [[ -z "${FORCE_PER_USER_HOMEBREW}" ]] &&
            [[ ! -d "${HOMEBREW_PREFIX}" || "$(/usr/bin/stat --printf "%u" "${HOMEBREW_PREFIX}")" == "${UID}" ]] &&
            have_sudo_access
    ); then
        if [[ -n "${SET_MIRRORS}" ]]; then
            exec_cmd "git clone --depth=1 https://mirrors.cernet.edu.cn/homebrew/install.git \"${TMP_DIR}/brew-install\""
            exec_cmd "NONINTERACTIVE=true /bin/bash \"${TMP_DIR}/brew-install/install.sh\""
        else
            exec_cmd 'NONINTERACTIVE=true /bin/bash -c "$(curl -fsSL https://github.com/Homebrew/install/raw/HEAD/install.sh)"'
        fi
    else
        HOMEBREW_PREFIX="${HOME}/.linuxbrew"
        if [[ ! -x "${HOMEBREW_PREFIX}/bin/brew" ]]; then
            exec_cmd 'git clone "${HOMEBREW_BREW_GIT_REMOTE:-https://github.com/Homebrew/brew}" "${HOME}/.linuxbrew/Homebrew"'
            exec_cmd 'mkdir "${HOME}/.linuxbrew/bin"'
            exec_cmd 'ln -sfn "../Homebrew/bin/brew" "${HOME}/.linuxbrew/bin"'
        fi
        exec_cmd 'eval "$("${HOME}/.linuxbrew/bin/brew" shellenv)"'
        exec_cmd 'brew update --quiet'
        exec_cmd 'chmod -R go-w "$(brew --prefix)/share/zsh"'
    fi
else
    HOMEBREW_PREFIX="$(brew --prefix)"
    if [[ -x "/home/linuxbrew/.linuxbrew/bin/brew" && "${HOMEBREW_PREFIX}" == "$(/home/linuxbrew/.linuxbrew/bin/brew --prefix)" ]]; then
        HOMEBREW_PREFIX="/home/linuxbrew/.linuxbrew"
    elif [[ -x "${HOME}/.linuxbrew/bin/brew" && "${HOMEBREW_PREFIX}" == "$("${HOME}/.linuxbrew/bin/brew" --prefix)" ]]; then
        HOMEBREW_PREFIX="${HOME}/.linuxbrew"
    fi
fi

if [[ "${HOMEBREW_PREFIX/#"${HOME}"\//}" == "${HOMEBREW_PREFIX}" ]]; then
    HOMEBREW_BREW="${HOMEBREW_PREFIX}/bin/brew"
else
    HOMEBREW_BREW="\"\${HOME}/${HOMEBREW_PREFIX/#"${HOME}"\//}/bin/brew\""
fi
exec_cmd "eval \"\$(${HOMEBREW_BREW} shellenv)\""
exec_cmd 'brew update --verbose'

# Install Oh-My-Zsh
export ZSH="${ZSH:-"${HOME}/.oh-my-zsh"}"
export ZSH_CUSTOM="${ZSH_CUSTOM:-"${ZSH}/custom"}"
export ZSH_CACHE_DIR="${ZSH_CACHE_DIR:-"${ZSH}/cache"}"

if [[ -d "${ZSH}/.git" && -f "${ZSH}/tools/upgrade.sh" ]]; then
    rm -f "${ZSH_CACHE_DIR}/.zsh-update" 2>/dev/null
    zsh "${ZSH}/tools/check_for_upgrade.sh" 2>/dev/null
    exec_cmd 'zsh "${ZSH}/tools/upgrade.sh" 2>&1'
elif [[ -d "${ZSH}" && ! -d "${ZSH}/.git" ]]; then
    exec_cmd 'git clone -c core.eol=lf -c core.autocrlf=false \
        -c fsck.zeroPaddedFilemode=ignore \
        -c fetch.fsck.zeroPaddedFilemode=ignore \
        -c receive.fsck.zeroPaddedFilemode=ignore \
        --depth=1 https://github.com/ohmyzsh/ohmyzsh.git "${TMP_DIR}/ohmyzsh" 2>&1'
    exec_cmd 'mv -f "${TMP_DIR}/ohmyzsh/.git" "${ZSH:-"${HOME}/.oh-my-zsh"}/.git"'
    exec_cmd 'git -C "${ZSH:-"${HOME}/.oh-my-zsh"}" reset --hard'
    rm -f "${HOME}"/.zcompdump* 2>/dev/null
else
    exec_cmd 'git clone -c core.eol=lf -c core.autocrlf=false \
        -c fsck.zeroPaddedFilemode=ignore \
        -c fetch.fsck.zeroPaddedFilemode=ignore \
        -c receive.fsck.zeroPaddedFilemode=ignore \
        --depth=1 https://github.com/ohmyzsh/ohmyzsh.git "${ZSH:-"${HOME}/.oh-my-zsh"}" 2>&1'
    rm -f "${HOME}"/.zcompdump* 2>/dev/null
fi

# Install Powerlevel10k theme and Zsh plugins
while read -r repo target; do
    if [[ ! -d "${ZSH_CUSTOM}/${target}/.git" ]]; then
        exec_cmd "git clone --depth=1 https://github.com/${repo}.git \"\${ZSH_CUSTOM}/${target}\" 2>&1"
    else
        exec_cmd "git -C \"\${ZSH_CUSTOM}/${target}\" pull --ff-only 2>&1"
    fi
done <<EOS
    romkatv/powerlevel10k                themes/powerlevel10k
    zsh-users/zsh-syntax-highlighting    plugins/zsh-syntax-highlighting
    zsh-users/zsh-autosuggestions        plugins/zsh-autosuggestions
    zsh-users/zsh-completions            plugins/zsh-completions
    conda-incubator/conda-zsh-completion plugins/conda-zsh-completion
EOS

# Install GitStatus
if [[ "${ZSH_CUSTOM}" == "${HOME}/.oh-my-zsh/custom" ]]; then
    GITSTATUS_DIR="../.oh-my-zsh/custom/themes/powerlevel10k/gitstatus"
else
    GITSTATUS_DIR="${ZSH_CUSTOM}/themes/powerlevel10k/gitstatus"
fi
ln -sfn "${GITSTATUS_DIR}" .dotfiles/gitstatus

# Install fzf
if [[ ! -d "${HOME}/.fzf" ]]; then
    exec_cmd 'git clone --depth=1 https://github.com/junegunn/fzf.git "${HOME}/.fzf" 2>&1'
else
    exec_cmd 'git -C "${HOME}/.fzf" pull --ff-only 2>&1'
fi
exec_cmd '"${HOME}/.fzf/install" --key-bindings --completion --no-update-rc'

exec_cmd 'chmod -R go-w "${ZSH}" "${HOME}/.fzf"'

# Configurations for RubyGems
backup_dotfiles .gemrc .dotfiles/.gemrc

cat >.dotfiles/.gemrc <<'EOF'
---
:backtrace: false
:bulk_threshold: 1000
:update_sources: true
:verbose: true
:concurrent_downloads: 8
EOF
if [[ -n "${SET_MIRRORS}" ]]; then
    cat >>.dotfiles/.gemrc <<'EOF'
:sources:
- https://mirrors.cernet.edu.cn/rubygems/
EOF
fi

ln -sf .dotfiles/.gemrc .
chmod 644 .dotfiles/.gemrc

# Configurations for Perl
export PERL_MB_OPT="--install_base \"${HOME}/.perl\""
export PERL_MM_OPT="INSTALL_BASE=\"${HOME}/.perl\""
export PERL_MM_USE_DEFAULT=1
exec_cmd "PERL_MM_USE_DEFAULT=1 http_proxy=\"\" https_proxy=\"\" ftp_proxy=\"\" perl -MCPAN -e 'mkmyconfig'"
exec_cmd "perl -MCPAN -e 'CPAN::HandleConfig->load();' \\
    -e 'CPAN::HandleConfig->edit(\"cleanup_after_install\", \"1\");' \\
    -e 'CPAN::HandleConfig->commit()'"
if [[ -n "${SET_MIRRORS}" ]]; then
    if ! (
        perl -MCPAN -e 'CPAN::HandleConfig->load();' -e 'CPAN::HandleConfig->prettyprint("urllist")' |
            grep -qF 'https://mirrors.cernet.edu.cn/CPAN/'
    ); then
        exec_cmd "perl -MCPAN -e 'CPAN::HandleConfig->load();' \\
            -e 'CPAN::HandleConfig->edit(\"urllist\", \"unshift\", \"https://mirrors.cernet.edu.cn/CPAN/\");' \\
            -e 'CPAN::HandleConfig->commit()'"
    fi
    exec_cmd "perl -MCPAN -e 'CPAN::HandleConfig->load();' \\
        -e 'CPAN::HandleConfig->edit(\"pushy_https\", 0);' \\
        -e 'CPAN::HandleConfig->commit()'"
fi
exec_cmd 'PERL_MM_OPT="INSTALL_BASE=\"${HOME}/.perl\"" cpan -i -T local::lib'
exec_cmd 'eval "$(LC_ALL='C' perl -I${HOME}/.perl/lib/perl5 -Mlocal::lib=${HOME}/.perl)"'
exec_cmd "cpan -i CPAN"
exec_cmd "AUTOMATED_TESTING=1 cpan -i Term::ReadLine::Perl Term::ReadKey"

# Configurations for Zsh
backup_dotfiles .dotfiles/.zshrc

HOMEBREW_SETTINGS='# Homebrew
'"eval \"\$(${HOMEBREW_BREW} shellenv)\""'
export HOMEBREW_BAT=true
export HOMEBREW_CLEANUP_MAX_AGE_DAYS=7
export HOMEBREW_DOWNLOAD_CONCURRENCY="auto"
export HOMEBREW_EDITOR="vim"
export HOMEBREW_FORCE_VENDOR_RUBY=true
export HOMEBREW_NO_ASK=true
export HOMEBREW_NO_ANALYTICS=true
export HOMEBREW_NO_AUTOREMOVE=true'
if [[ -n "${SET_MIRRORS}" ]]; then
    HOMEBREW_SETTINGS+='
export HOMEBREW_BREW_GIT_REMOTE="https://mirrors.cernet.edu.cn/homebrew/brew.git"
export HOMEBREW_CORE_GIT_REMOTE="https://mirrors.cernet.edu.cn/homebrew/homebrew-core.git"
export HOMEBREW_API_DOMAIN="https://mirrors.cernet.edu.cn/homebrew-bottles/api"
export HOMEBREW_BOTTLE_DOMAIN="https://mirrors.cernet.edu.cn/homebrew-bottles"
export HOMEBREW_PIP_INDEX_URL="https://mirrors.cernet.edu.cn/pypi/web/simple"'
fi
HOMEBREW_SETTINGS+='
if [[ -d "$(brew --repository homebrew/core)/.git" ]]; then
    export HOMEBREW_NO_INSTALL_FROM_API=true
fi
if [[ -n "${HOMEBREW_NO_INSTALL_FROM_API}" ]]; then
    export HOMEBREW_VERBOSE=true
fi
__COMMAND_NOT_FOUND_HANDLER="${HOMEBREW_REPOSITORY}/Library/Homebrew/command-not-found/handler.sh"
if [[ -f "${__COMMAND_NOT_FOUND_HANDLER}" ]]; then
    source "${__COMMAND_NOT_FOUND_HANDLER}"
fi
unset __COMMAND_NOT_FOUND_HANDLER
function brew() { \command brew "$@"; \local rc="$?"; \builtin hash -r &>/dev/null; \return "${rc}"; }'
cat >.dotfiles/.zshrc <<'EOF'
# Source global definitions
# Include /etc/profile if it exists
if [[ -f /etc/profile ]]; then
    source /etc/profile
fi

# Include /etc/zsh/zprofile if it exists
if [[ -f /etc/zsh/zprofile ]]; then
    source /etc/zsh/zprofile
fi

# Include /etc/zsh/zshrc if it exists
if [[ -f /etc/zsh/zshrc ]]; then
    source /etc/zsh/zshrc
fi

# Set PATH so it includes user's private bin if it exists
if [[ -d "${HOME}/.local/bin" ]]; then
    export PATH="${HOME}/.local/bin${PATH:+:"${PATH}"}"
fi

# Set C_INCLUDE_PATH and CPLUS_INCLUDE_PATH so it includes user's private include if it exists
if [[ -d "${HOME}/.local/include" ]]; then
    export C_INCLUDE_PATH="${HOME}/.local/include${C_INCLUDE_PATH:+:"${C_INCLUDE_PATH}"}"
    export CPLUS_INCLUDE_PATH="${HOME}/.local/include${CPLUS_INCLUDE_PATH:+:"${CPLUS_INCLUDE_PATH}"}"
fi

# Set LIBRARY_PATH and LD_LIBRARY_PATH so it includes user's private lib if it exists
if [[ -d "${HOME}/.local/lib" ]]; then
    export LIBRARY_PATH="${HOME}/.local/lib${LIBRARY_PATH:+:"${LIBRARY_PATH}"}"
    export LD_LIBRARY_PATH="${HOME}/.local/lib${LD_LIBRARY_PATH:+:"${LD_LIBRARY_PATH}"}"
fi
if [[ -d "${HOME}/.local/lib64" ]]; then
    export LIBRARY_PATH="${HOME}/.local/lib64${LIBRARY_PATH:+:"${LIBRARY_PATH}"}"
    export LD_LIBRARY_PATH="${HOME}/.local/lib64${LD_LIBRARY_PATH:+:"${LD_LIBRARY_PATH}"}"
fi

# User specific environment
export TERM="xterm-256color"
export LESS="-R -M -i -j5"
export CLICOLOR=1
export LSCOLORS="${LSCOLORS:-"GxFxCxDxBxegedabagaced"}"

# Locale
export LANG="en_US.UTF-8"
export LANGUAGE="en:C"
if [[ -x "$(command -v locale)" ]]; then
    eval "$(LC_ALL="" LC_TIME="C.UTF-8" locale | sed 's/^/export /')"
fi
export LC_ALL="${LANG}"

EOF
cat >>.dotfiles/.zshrc <<EOF
${HOMEBREW_SETTINGS}

# Conda
# >>> conda initialize >>>
# !! Contents within this block are managed by 'conda init' !!
if __conda_setup="\$(CONDA_REPORT_ERRORS=false "${CONDA_DIR}/bin/conda" shell.zsh hook 2>/dev/null)"; then
    eval "\${__conda_setup}"
else
    if [[ -f "${CONDA_DIR}/etc/profile.d/conda.sh" ]]; then
        source "${CONDA_DIR}/etc/profile.d/conda.sh"
    else
        export PATH="${CONDA_DIR}/bin\${PATH:+:"\${PATH}"}"
    fi
fi
unset __conda_setup

# >>> mamba initialize >>>
# !! Contents within this block are managed by 'mamba shell init' !!
export MAMBA_ROOT_PREFIX="${CONDA_DIR}"
export MAMBA_EXE="\${MAMBA_ROOT_PREFIX}/bin/mamba"
if __mamba_setup="\$("\${MAMBA_EXE}" shell hook --shell zsh --root-prefix "\${MAMBA_ROOT_PREFIX}" 2>/dev/null)"; then
    eval "\${__mamba_setup}"
else
    alias mamba="\${MAMBA_EXE}"
fi
unset __mamba_setup
# <<< mamba initialize <<<

__CONDA_PREFIX="\${CONDA_PREFIX}"
while [[ -n "\${CONDA_PREFIX}" ]]; do
    conda deactivate
done
# <<< conda initialize <<<

EOF
cat >>.dotfiles/.zshrc <<'EOF'
# CXX Compilers
export CC="${CC:-"/usr/bin/gcc"}"
export CXX="${CXX:-"/usr/bin/g++"}"
export FC="${FC:-"/usr/bin/gfortran"}"
export OMPI_CC="${CC}" MPICH_CC="${CC}"
export OMPI_CXX="${CXX}" MPICH_CXX="${CXX}"
export OMPI_FC="${FC}" MPICH_FC="${FC}"

# CUDA Toolkit
export CUDA_HOME="${CUDA_HOME:-/usr/local/cuda}"
if [[ -d "${CUDA_HOME}" || -L "${CUDA_HOME}" ]]; then
    export PATH="${CUDA_HOME}/bin${PATH:+:"${PATH}"}"
    export C_INCLUDE_PATH="${CUDA_HOME}/include:${CUDA_HOME}/extras/CUPTI/include${C_INCLUDE_PATH:+:"${C_INCLUDE_PATH}"}"
    export CPLUS_INCLUDE_PATH="${CUDA_HOME}/include:${CUDA_HOME}/extras/CUPTI/include${CPLUS_INCLUDE_PATH:+:"${CPLUS_INCLUDE_PATH}"}"
    export LIBRARY_PATH="${CUDA_HOME}/lib64:${CUDA_HOME}/extras/CUPTI/lib64${LIBRARY_PATH:+:"${LIBRARY_PATH}"}"
    export LD_LIBRARY_PATH="${CUDA_HOME}/lib64:${CUDA_HOME}/extras/CUPTI/lib64${LD_LIBRARY_PATH:+:"${LD_LIBRARY_PATH}"}"
else
    unset CUDA_HOME
fi

# Zsh
export FPATH="${HOMEBREW_PREFIX}/share/zsh/site-functions${FPATH:+:"${FPATH}"}:${HOMEBREW_PREFIX}/share/zsh/functions"

# Go
export GOPATH="${GOPATH:-"${HOME}/.go"}"
export GOBIN="${GOBIN:-"${GOPATH}/bin"}"
export PATH="${GOBIN}${PATH:+:"${PATH}"}"

# Rust
if [[ -f "${HOME}/.cargo/env" ]]; then
    source "${HOME}/.cargo/env"
fi

# Ruby
if [[ -x "$(command -v ruby)" && -x "$(command -v gem)" ]]; then
    export RUBYOPT="-W0"
    export PATH="$(ruby -r rubygems -e 'puts Gem.dir')/bin${PATH:+:"${PATH}"}"
    export PATH="$(ruby -r rubygems -e 'puts Gem.user_dir')/bin${PATH:+:"${PATH}"}"
fi

# Perl
eval "$(LC_ALL="C" perl -I"${HOME}/.perl/lib/perl5" -Mlocal::lib="${HOME}/.perl")"

# fzf
if [[ -f "${HOME}/.fzf.zsh" ]]; then
    source "${HOME}/.fzf.zsh"
fi
if [[ -x "$(command -v fdfind)" ]]; then
    alias fd='fdfind'
    export FZF_DEFAULT_COMMAND="fdfind --type file --follow --hidden --no-ignore-vcs --exclude '.git' --exclude '[Mm]iniforge3' --exclude '[Mm]iniconda3' --exclude '[Aa]naconda3' --color=always"
elif [[ -x "$(command -v fd)" ]]; then
    export FZF_DEFAULT_COMMAND="fd --type file --follow --hidden --no-ignore-vcs --exclude '.git' --exclude '[Mm]iniforge3' --exclude '[Mm]iniconda3' --exclude '[Aa]naconda3' --color=always"
fi
if [[ -n "${FZF_DEFAULT_COMMAND}" ]]; then
    export FZF_CTRL_T_COMMAND="${FZF_DEFAULT_COMMAND}"
fi
if [[ -x "$(command -v batcat)" ]]; then
    alias bat='batcat'
    FZF_PREVIEW_COMMAND="(batcat --color=always {} || highlight -O ansi {} || cat {}) 2>/dev/null | head -100"
else
    FZF_PREVIEW_COMMAND="(bat --color=always {} || highlight -O ansi {} || cat {}) 2>/dev/null | head -100"
fi
export FZF_DEFAULT_OPTS="--height=40% --layout=reverse --ansi --preview='${FZF_PREVIEW_COMMAND}'"

# bat
export BAT_THEME="Monokai Extended"

# nvitop
if [[ -x "$(command -v uvx)" ]]; then
    alias nvitop='uvx nvitop'
fi

# Conda
if [[ -n "${__CONDA_PREFIX}" ]]; then
    conda activate "${__CONDA_PREFIX}"
fi
unset __CONDA_PREFIX

# Remove duplicate entries
function __remove_duplicate() {
    local sep name value
    sep="$1"
    shift
    while [[ "$#" -gt 0 ]]; do
        name="$1"
        shift
        if [[ -z "${name}" ]]; then
            break
        fi
        value="$(
            eval "printf \"%s%s\" \"\$${name}\" \"${sep}\"" |
                /usr/bin/awk -v RS="${sep}" 'BEGIN { idx = 0; }
                { if (!(exists[$0]++)) printf("%s%s", (!(idx++) ? "" : RS), $0); }'
        )"
        if [[ -n "${value}" ]]; then
            export "${name}"="${value}"
        else
            unset "${name}"
        fi
    done
}
__remove_duplicate ':' PATH
__remove_duplicate ':' {C,CPLUS}_INCLUDE_PATH
__remove_duplicate ':' {,LD_}LIBRARY_PATH
__remove_duplicate ':' FPATH
unset -f __remove_duplicate

# Utilities
if [[ -f "${HOME}/.dotfiles/utilities.sh" ]]; then
    source "${HOME}/.dotfiles/utilities.sh"
fi

# Path to your oh-my-zsh installation.
export ZSH="${HOME}/.oh-my-zsh"
ZSH_COMPDUMP="${HOME}/.zcompdump"
HISTFILE="${HOME}/.zsh_history"
EOF
cat >>.dotfiles/.zshrc <<EOF
DEFAULT_USER="${USER}"

EOF
cat >>.dotfiles/.zshrc <<'EOF'
# Set name of the theme to load --- if set to "random", it will
# load a random theme each time Oh My Zsh is loaded, in which case,
# to know which specific one was loaded, run: echo "${RANDOM_THEME}"
# See https://github.com/ohmyzsh/ohmyzsh/wiki/Themes
ZSH_THEME="powerlevel10k/powerlevel10k"

# Powerlevel10k configurations
typeset -g POWERLEVEL9K_MODE="nerdfont-complete"
typeset -g POWERLEVEL9K_PROMPT_ON_NEWLINE=true
typeset -g POWERLEVEL9K_RPROMPT_ON_NEWLINE=false
typeset -g POWERLEVEL9K_MULTILINE_FIRST_PROMPT_PREFIX=""
typeset -g POWERLEVEL9K_MULTILINE_LAST_PROMPT_PREFIX="%K{white}%F{black} \ue795 \uf155 %f%k%F{white}\ue0b0%f "
typeset -g POWERLEVEL9K_LEFT_PROMPT_ELEMENTS=(virtualenv anaconda pyenv context root_indicator dir dir_writable vcs)
typeset -g POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS=(command_execution_time status background_jobs time ssh)
typeset -g POWERLEVEL9K_SHORTEN_DIR_LENGTH=1
typeset -g POWERLEVEL9K_SHORTEN_STRATEGY="truncate_to_unique"
typeset -g POWERLEVEL9K_DIR_ANCHOR_BOLD=true
typeset -g POWERLEVEL9K_DIR_MAX_LENGTH='75%'
typeset -g GITSTATUS_NUM_THREADS=4
typeset -g POWERLEVEL9K_VCS_PUSH_INCOMING_CHANGES_ICON='\uf0a8 '
typeset -g POWERLEVEL9K_VCS_PUSH_OUTGOING_CHANGES_ICON='\uf0a9 '
typeset -g POWERLEVEL9K_VCS_SHORTEN_DELIMITER="…"
typeset -g POWERLEVEL9K_VCS_MAX_INDEX_SIZE_DIRTY=-1
typeset -g POWERLEVEL9K_VCS_{STAGED,UNSTAGED,UNTRACKED,CONFLICTED,COMMITS_AHEAD,COMMITS_BEHIND}_MAX_NUM=-1
typeset -g POWERLEVEL9K_VCS_DISABLED_WORKDIR_PATTERN='~'
# Formatter for Git status.
#
# Example output: master wip ⇣42⇡42 *42 merge ~42 +42 !42 ?42.
#
# VCS_STATUS_* parameters are set by gitstatus plugin. See reference:
# https://github.com/romkatv/gitstatus/blob/master/gitstatus.plugin.zsh.
function _p9k_gitstatus_formatter() {
    emulate -L zsh

    if [[ -n "${P9K_CONTENT}" ]]; then
        # If P9K_CONTENT is not empty, use it. It's either "loading" or from vcs_info (not from
        # gitstatus plugin). VCS_STATUS_* parameters are not available in this case.
        _p9k_gitstatus_format="${P9K_CONTENT}"
        return
    fi

    # Styling for different parts of Git status.
    local       meta='%7F' # white foreground
    local      clean='%0F' # black foreground
    local   modified='%0F' # black foreground
    local  untracked='%0F' # black foreground
    local conflicted='%1F' # red foreground

    local res="${meta}${clean}$(print_icon VCS_COMMIT_ICON)${VCS_STATUS_COMMIT[1,6]}"

    if [[ -n "${VCS_STATUS_LOCAL_BRANCH}" ]]; then
        local branch="${(V)VCS_STATUS_LOCAL_BRANCH}"
        # If local branch name is at most 9 characters long, show it in full.
        # Otherwise show the first 4 … the last 4.
        (( ${#branch} > 9 )) && branch[5,-5]="${(g::)POWERLEVEL9K_VCS_SHORTEN_DELIMITER}"
        res+=" ${clean}$(print_icon VCS_BRANCH_ICON)${branch//\%/%%}"
    fi

    if [[ -n "${VCS_STATUS_TAG}" ]]; then
        local tag="${(V)VCS_STATUS_TAG}"
        (( ${#tag} > 9 )) && tag[5,-5]="${(g::)POWERLEVEL9K_VCS_SHORTEN_DELIMITER}"
        res+=" ${meta}$(print_icon VCS_TAG_ICON)${clean}${tag//\%/%%}"
    fi

    # Show tracking branch name if it differs from local branch.
    if [[ -n "${VCS_STATUS_REMOTE_BRANCH:#"${VCS_STATUS_LOCAL_BRANCH}"}" ]]; then
        res+=" ${meta}:${clean}${(V)VCS_STATUS_REMOTE_BRANCH//\%/%%}"
    fi

    # Display "wip" if the latest commit's summary contains "wip" or "WIP".
    if [[ "${VCS_STATUS_COMMIT_SUMMARY}" == (|*[^[:alnum:]])(wip|WIP)(|[^[:alnum:]]*) ]]; then
        res+=" ${modified}wip"
    fi

    # ⇣42 if behind the remote.
    (( VCS_STATUS_COMMITS_BEHIND )) && res+=" ${clean}$(print_icon VCS_INCOMING_CHANGES_ICON)${VCS_STATUS_COMMITS_BEHIND}"
    # ⇡42 if ahead of the remote.
    (( VCS_STATUS_COMMITS_AHEAD  )) && res+=" ${clean}$(print_icon VCS_OUTGOING_CHANGES_ICON)${VCS_STATUS_COMMITS_AHEAD}"
    # ⇠42 if behind the push remote.
    (( VCS_STATUS_PUSH_COMMITS_BEHIND )) && res+=" ${clean}$(print_icon VCS_PUSH_INCOMING_CHANGES_ICON)${VCS_STATUS_PUSH_COMMITS_BEHIND}"
    # ⇢42 if ahead of the push remote.
    (( VCS_STATUS_PUSH_COMMITS_AHEAD  )) && res+=" ${clean}$(print_icon VCS_PUSH_OUTGOING_CHANGES_ICON)${VCS_STATUS_PUSH_COMMITS_AHEAD}"
    # *42 if have stashes.
    (( VCS_STATUS_STASHES        )) && res+=" ${clean}$(print_icon VCS_STASH_ICON)${VCS_STATUS_STASHES}"
    # 'merge' if the repo is in an unusual state.
    [[ -n "${VCS_STATUS_ACTION}" ]] && res+=" ${conflicted}${VCS_STATUS_ACTION//\%/%%}"
    # ~42 if have merge conflicts.
    (( VCS_STATUS_NUM_CONFLICTED )) && res+=" ${conflicted}${VCS_STATUS_NUM_CONFLICTED}"
    # +42 if have staged changes.
    (( VCS_STATUS_NUM_STAGED     )) && res+=" ${modified}$(print_icon VCS_STAGED_ICON)${VCS_STATUS_NUM_STAGED}"
    # !42 if have unstaged changes.
    (( VCS_STATUS_NUM_UNSTAGED   )) && res+=" ${modified}$(print_icon VCS_UNSTAGED_ICON)${VCS_STATUS_NUM_UNSTAGED}"
    (( VCS_STATUS_NUM_UNTRACKED  )) && res+=" ${untracked}$(print_icon VCS_UNTRACKED_ICON)${VCS_STATUS_NUM_UNTRACKED}"
    (( VCS_STATUS_HAS_UNSTAGED == -1 )) && res+=" ${modified}─"

    _p9k_gitstatus_format="${res}"
}
functions -M _p9k_gitstatus_formatter 2>/dev/null
typeset -g POWERLEVEL9K_VCS_DISABLE_GITSTATUS_FORMATTING=true
typeset -g POWERLEVEL9K_VCS_CONTENT_EXPANSION='${$((_p9k_gitstatus_formatter()))+${_p9k_gitstatus_format}}'

# Set list of themes to pick from when loading at random
# Setting this variable when ZSH_THEME=random will cause zsh to load
# a theme from this variable instead of looking in ${ZSH}/themes/
# If set to an empty array, this variable will have no effect.
# ZSH_THEME_RANDOM_CANDIDATES=( "robbyrussell" "agnoster" )

# Uncomment the following line to use case-sensitive completion.
# CASE_SENSITIVE="true"

# Uncomment the following line to use hyphen-insensitive completion.
# Case-sensitive completion must be off. _ and - will be interchangeable.
# HYPHEN_INSENSITIVE="true"

# Uncomment one of the following lines to change the auto-update behavior
# zstyle ':omz:update' mode disabled  # disable automatic updates
# zstyle ':omz:update' mode auto      # update automatically without asking
# zstyle ':omz:update' mode reminder  # just remind me to update when it's time

# Uncomment the following line to change how often to auto-update (in days).
# zstyle ':omz:update' frequency 13

# Uncomment the following line if pasting URLs and other text is messed up.
# DISABLE_MAGIC_FUNCTIONS="true"

# Uncomment the following line to disable colors in ls.
# DISABLE_LS_COLORS="true"

# Uncomment the following line to disable auto-setting terminal title.
# DISABLE_AUTO_TITLE="true"

# Uncomment the following line to enable command auto-correction.
# ENABLE_CORRECTION="true"

# Uncomment the following line to display red dots whilst waiting for completion.
# You can also set it to another string to have that shown instead of the default red dots.
# e.g. COMPLETION_WAITING_DOTS="%F{yellow}waiting...%f"
# COMPLETION_WAITING_DOTS="true"

# Uncomment the following line if you want to disable marking untracked files
# under VCS as dirty. This makes repository status check for large repositories
# much, much faster.
# DISABLE_UNTRACKED_FILES_DIRTY="true"

# Uncomment the following line if you want to change the command execution time
# stamp shown in the history command output.
# You can set one of the optional three formats:
# "mm/dd/yyyy"|"dd.mm.yyyy"|"yyyy-mm-dd"
# or set a custom format using the strftime function format specifications,
# see 'man strftime' for details.
# HIST_STAMPS="mm/dd/yyyy"

# Would you like to use another custom folder than ${ZSH}/custom?
# ZSH_CUSTOM=/path/to/new-custom-folder

# Which plugins would you like to load?
# Standard plugins can be found in ${ZSH}/plugins/
# Custom plugins may be added to ${ZSH_CUSTOM}/plugins/
# Example format: plugins=(rails git textmate ruby lighthouse)
# Add wisely, as too many plugins slow down shell startup.
plugins=(
    ubuntu
    zsh-syntax-highlighting
    zsh-autosuggestions
    zsh-completions
    conda-zsh-completion
    colorize
    colored-man-pages
    fzf
    copyfile
    copypath
    cp
    rsync
    alias-finder
    git
    git-auto-fetch
    python
    pip
    rust
    docker
    tmux
    brew
    vscode
)

ZSH_COLORIZE_STYLE="monokai"
ZSH_AUTOSUGGEST_STRATEGY=(history completion)
if [[ "${EUID:-"${UID}"}" -eq 0 ]]; then
    ZSH_DISABLE_COMPFIX=true
fi

source "${ZSH}/oh-my-zsh.sh"

# User configuration

# export MANPATH="/usr/local/man${MANPATH:+:"${MANPATH}"}"

# You may need to manually set your language environment
# export LANG=en_US.UTF-8

# Preferred editor for local and remote sessions
# if [[ -n "${SSH_CONNECTION}" ]]; then
#   export EDITOR='vim'
# else
#   export EDITOR='mvim'
# fi

# Compilation flags
# export ARCHFLAGS="-arch x86_64"

# Set personal aliases, overriding those provided by Oh My Zsh libs,
# plugins, and themes. Aliases can be placed here, though Oh My Zsh
# users are encouraged to define aliases within a top-level file in
# the ${ZSH_CUSTOM} folder, with .zsh extension. Examples:
# - ${ZSH_CUSTOM}/aliases.zsh
# - ${ZSH_CUSTOM}/macos.zsh
# For a full list of active aliases, run `alias`.
#
# Example aliases
# alias zshconfig="mate ~/.zshrc"
# alias ohmyzsh="mate ~/.oh-my-zsh"

# Set personal aliases
alias bubo='brew update --verbose && brew outdated'
alias bubc='brew upgrade && brew cleanup --scrub --prune 7'
alias lsa='ls -A'
alias l='ls -alh'
alias ll='ls -lh'
alias la='ls -Alh'

if [[ -z "${P10K_LEAN_STYLE}" ]]; then
    # Setup eza
    if [[ -x "$(command -v eza)" ]]; then
        alias ls='eza --header --group-directories-first --group --binary --time-style="+%Y-%m-%d %H:%M:%S" --color=auto --classify=auto --icons=auto --git'
    fi
else
    # Setup eza
    if [[ -x "$(command -v eza)" ]]; then
        alias ls='eza --header --group-directories-first --group --binary --time-style="+%Y-%m-%d %H:%M:%S" --color=auto --classify=auto --icons=never --git'
    fi
    # Use Powerlevel10k Lean style
    source "${ZSH_CUSTOM}/themes/powerlevel10k/config/p10k-lean.zsh"
    POWERLEVEL9K_MODE="compatible"
    POWERLEVEL9K_LEFT_PROMPT_ELEMENTS=(virtualenv anaconda pyenv context root_indicator dir vcs newline prompt_char)
    POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS=(status command_execution_time background_jobs time ssh)
    POWERLEVEL9K_MULTILINE_FIRST_PROMPT_GAP_CHAR='·'
    POWERLEVEL9K_LEFT_PROMPT_LAST_SEGMENT_END_SYMBOL=' '
    POWERLEVEL9K_RIGHT_PROMPT_FIRST_SEGMENT_START_SYMBOL=' '
    POWERLEVEL9K_EMPTY_LINE_LEFT_PROMPT_FIRST_SEGMENT_END_SYMBOL='%{%}'
    POWERLEVEL9K_EMPTY_LINE_RIGHT_PROMPT_FIRST_SEGMENT_START_SYMBOL='%{%}'
    POWERLEVEL9K_STATUS_ERROR=true
    POWERLEVEL9K_ANACONDA_SHOW_PYTHON_VERSION=true
    POWERLEVEL9K_ANACONDA_CONTENT_EXPANSION='${P9K_CONTENT}'
    POWERLEVEL9K_ANACONDA_LEFT_DELIMITER='('
    POWERLEVEL9K_ANACONDA_RIGHT_DELIMITER=')'
    POWERLEVEL9K_VIRTUALENV_SHOW_PYTHON_VERSION=true
    POWERLEVEL9K_PYENV_CONTENT_EXPANSION='${P9K_CONTENT}'
    POWERLEVEL9K_VIRTUALENV_LEFT_DELIMITER='('
    POWERLEVEL9K_VIRTUALENV_RIGHT_DELIMITER=')'
    p10k reload
fi
EOF

ln -sf .dotfiles/.zshrc .
chmod 644 .dotfiles/.zshrc

# Configurations for Zsh Powerlevel10k Lean style
SHEBANG='#!/bin/sh'
COMMAND='P10K_LEAN_STYLE=true exec /usr/bin/zsh "$@"'
cat >"${TMP_DIR}/zsh-lean" <<EOF
${SHEBANG}
${COMMAND}
EOF
mkdir -p "${HOME}/.local/bin"
exec_cmd "cp -f \"\${TMP_DIR}/zsh-lean\" \"\${HOME}/.local/bin/zsh-lean\""
chmod 755 "${HOME}/.local/bin/zsh-lean"
if have_sudo_access; then
    if [[ ! -d "/usr/local/bin" ]]; then
        exec_cmd 'sudo mkdir -p "/usr/local/bin"'
    fi
    if [[ ! -x "/usr/local/bin/zsh-lean" || -L "/usr/local/bin/zsh-lean" ]] ||
        ! diff -EB "/usr/local/bin/zsh-lean" "${TMP_DIR}/zsh-lean" &>/dev/null; then
        if [[ -f "/usr/local/bin/zsh-lean" ]]; then
            exec_cmd 'sudo rm -f /usr/local/bin/zsh-lean'
        fi
        exec_cmd "printf \"%s\\n\" '${SHEBANG}' '${COMMAND}' | sudo tee /usr/local/bin/zsh-lean"
        exec_cmd 'sudo chmod 755 /usr/local/bin/zsh-lean'
    fi
    if ! grep -qF '/usr/local/bin/zsh-lean' /etc/shells; then
        exec_cmd 'echo "/usr/local/bin/zsh-lean" | sudo tee -a /etc/shells'
    fi
fi

# Add utility script file
backup_dotfiles .dotfiles/utilities.sh

cat >.dotfiles/utilities.sh <<'EOF'
function exec_cmd() {
    if [[ -x "/usr/bin/awk" ]]; then
        printf "%s" "$@" | /usr/bin/awk \
            'BEGIN {
                RESET = "\033[0m";
                BOLD = "\033[1m";
                UNDERLINE = "\033[4m";
                UNDERLINEOFF = "\033[24m";
                RED = "\033[31m";
                GREEN = "\033[32m";
                YELLOW = "\033[33m";
                WHITE = "\033[37m";
                GRAY = "\033[90m";
                IDENTIFIER = "[_a-zA-Z][_a-zA-Z0-9]*";
                idx = 0;
                in_string = 0;
                double_quoted = 1;
                printf("%s$", RESET BOLD WHITE);
            }
            {
                for (i = 1; i <= NF; ++i) {
                    style = WHITE;
                    post_style = WHITE;
                    if (!in_string) {
                        if ($i ~ /^-/)
                            style = YELLOW;
                        else if ($i ~ /(^|\/)sudo$/ && idx == 0) {
                            style = UNDERLINE GREEN;
                            post_style = UNDERLINEOFF WHITE;
                        }
                        else if ($i ~ "^" IDENTIFIER "=" && idx == 0) {
                            style = GRAY;
                            '"if (\$i ~ \"^\" IDENTIFIER \"=[\\\"']\") {"'
                                in_string = 1;
                                double_quoted = ($i ~ "^" IDENTIFIER "=\"");
                            }
                        }
                        else if ($i ~ /^[12&]?>>?/ || $i == "\\")
                            style = RED;
                        else {
                            ++idx;
                            '"if (\$i ~ /^[\"']/) {"'
                                in_string = 1;
                                double_quoted = ($i ~ /^"/);
                            }
                            if (idx == 1)
                                style = GREEN;
                        }
                    }
                    if (in_string) {
                        if (style == WHITE)
                            style = "";
                        post_style = "";
                        '"if ((double_quoted && \$i ~ /\";?\$/ && \$i !~ /\\\\\";?\$/) || (!double_quoted && \$i ~ /';?\$/))"'
                            in_string = 0;
                    }
                    if (($i ~ /;$/ && $i !~ /\\;$/) || $i == "|" || $i == "||" || $i == "&&") {
                        if (!in_string) {
                            idx = 0;
                            if ($i !~ /;$/)
                                style = RED;
                        }
                    }
                    if ($i ~ /;$/ && $i !~ /\\;$/)
                        printf(" %s%s%s;%s", style, substr($i, 1, length($i) - 1), (in_string ? WHITE : RED), post_style);
                    else
                        printf(" %s%s%s", style, $i, post_style);
                    if ($i == "\\")
                        printf("\n\t");
                }
            }
            END {
                printf("%s\n", RESET);
            }' >&2 || true
    else
        echo "\$ $*" >&2 || true
    fi
    # Return failures outside `eval` so `bash -c` preserves the EXIT handler's function context.
    eval "$@" || return "$?"
}

function have_sudo_access() {
    if [[ "${EUID:-"${UID}"}" -eq 0 ]]; then
        return 0
    fi

    if [[ ! -x "/usr/bin/sudo" ]]; then
        return 1
    fi

    local -a sudo_cmd=("/usr/bin/sudo")
    if [[ -n "${SUDO_ASKPASS-}" ]]; then
        sudo_cmd+=("-A")
    fi

    if [[ -z "${__HAVE_SUDO_ACCESS-}" ]]; then
        local RESET="\033[0m"
        local BOLD="\033[1m"
        local YELLOW="\033[33m"
        local BLUE="\033[34m"
        local WHITE="\033[37m"
        echo -e "${BOLD}${BLUE}==> ${WHITE}Checking sudo access (press ${YELLOW}Ctrl+C${WHITE} to run as normal user).${RESET}" >&2
        # Probe the command itself because `sudo -v` can require a password with `NOPASSWD`.
        exec_cmd "${sudo_cmd[*]} /bin/mkdir -p /"
        __HAVE_SUDO_ACCESS="$?"
    fi

    return "${__HAVE_SUDO_ACCESS}"
}

function upgrade_ubuntu() {
    # Upgrade packages
    exec_cmd 'sudo apt-get update'
    exec_cmd 'sudo apt-get dist-upgrade --yes'
    exec_cmd 'sudo apt-get full-upgrade --yes'
    exec_cmd 'sudo apt-get upgrade --yes'

    # Remove unused packages
    exec_cmd 'sudo apt-get autoremove --purge --yes'

    # Clean up cache
    exec_cmd 'sudo apt-get autoclean'
}

function upgrade_homebrew() {
    # Upgrade Homebrew
    exec_cmd 'brew update --verbose'
    exec_cmd 'brew outdated --greedy'

    # Upgrade Homebrew formulae
    exec_cmd 'brew upgrade'

    # Uninstall formulae that no longer needed
    exec_cmd 'brew autoremove --verbose'

    # Clean up Homebrew cache
    exec_cmd 'brew cleanup --scrub --prune 7'
}

function upgrade_ohmyzsh() {
    local repo

    # Set oh-my-zsh installation path
    export ZSH="${ZSH:-"${HOME}/.oh-my-zsh"}"
    export ZSH_CUSTOM="${ZSH_CUSTOM:-"${ZSH}/custom"}"
    export ZSH_CACHE_DIR="${ZSH_CACHE_DIR:-"${ZSH}/cache"}"

    # Upgrade oh my zsh
    rm -f "${ZSH_CACHE_DIR}/.zsh-update" 2>/dev/null
    zsh "${ZSH}/tools/check_for_upgrade.sh" 2>/dev/null
    exec_cmd 'zsh "${ZSH}/tools/upgrade.sh"'
    exec_cmd 'git -C "${ZSH}" fetch --prune'
    exec_cmd 'git -C "${ZSH}" gc --prune=all'

    # Upgrade themes and plugins
    while read -r repo; do
        exec_cmd "git -C \"\${ZSH_CUSTOM}/${repo}\" pull --prune --ff-only"
        exec_cmd "git -C \"\${ZSH_CUSTOM}/${repo}\" gc --prune=all"
    done < <(
        cd "${ZSH_CUSTOM}" &&
            find -L . -mindepth 3 -maxdepth 3 -not -empty -type d -name '.git' -prune -exec dirname '{}' ';' |
            cut -c3-
    )

    # Remove old zcompdump file
    rm -f "${ZSH_COMPDUMP:-"${ZDOTDIR:-"${HOME}"}"/.zcompdump}" &>/dev/null
}

function upgrade_fzf() {
    exec_cmd 'git -C "${HOME}/.fzf" pull --prune --ff-only'
    exec_cmd 'git -C "${HOME}/.fzf" gc --prune=all'
    exec_cmd '"${HOME}/.fzf/install" --key-bindings --completion --no-update-rc'
}

function upgrade_vim() {
    exec_cmd 'vim -c "PlugUpgrade | PlugUpdate | sleep 5 | quitall"'
}

function upgrade_gems() {
    if have_sudo_access; then
        if [[ "$(command -v gem)" != /usr/bin/gem && "$(command -v gem)" != /bin/gem ]]; then
            exec_cmd 'sudo gem update --system --config-file "${HOME}/.gemrc"'
        fi
        exec_cmd 'sudo gem update --config-file "${HOME}/.gemrc"'
        exec_cmd 'sudo gem cleanup --config-file "${HOME}/.gemrc"'
    fi
    exec_cmd 'gem update --user-install'
    exec_cmd 'gem cleanup --user-install'
}

function upgrade_cpan() {
    exec_cmd 'cpan -u'
}

function upgrade_conda() {
    local env cmds

    # Upgrade Conda and Mamba
    if conda self update --help 2>/dev/null | grep -q -- '--yes'; then
        exec_cmd 'CONDA_CHANNEL_PRIORITY=disabled conda self update --yes'
        exec_cmd 'conda update mamba --name=base --yes'
    else
        exec_cmd 'conda update conda mamba --name=base --yes'
    fi

    # Upgrade Conda packages in each environment
    while read -r env; do
        cmds="conda update --all --yes"
        if conda list --full-name anaconda --name="${env}" | grep -q '^anaconda[^-]'; then
            cmds="${cmds}; conda update anaconda --yes"
        fi
        exec_cmd "conda activate ${env}; ${cmds}; conda deactivate"
    done < <(conda info --envs | awk 'NF > 0 && $0 !~ /^#.*/ { print $1 }')

    # Clean up Conda cache
    exec_cmd 'conda clean --all --yes'
}

function foreach_conda_env_do() {
    local env

    # Execute in each Conda environment
    while read -r env; do
        exec_cmd "conda activate ${env}; ${*}; conda deactivate"
    done < <(conda info --envs | awk 'NF > 0 && $0 !~ /^#.*/ { print $1 }')
}

function upgrade_packages() {
    unset __HAVE_SUDO_ACCESS

    if have_sudo_access; then
        upgrade_ubuntu
    fi
    upgrade_homebrew
    upgrade_ohmyzsh
    upgrade_fzf
    if [[ -x "$(command -v vim)" ]]; then
        upgrade_vim
    fi
    # upgrade_gems
    # upgrade_cpan
    # upgrade_conda

    if [[ -n "${ZSH_VERSION}" ]]; then
        rm -f "${ZSH_COMPDUMP:-"${ZDOTDIR:-"${HOME}"}"/.zcompdump}" &>/dev/null
        if [[ -f "${ZDOTDIR:-"${HOME}"}/.zshrc" ]]; then
            source "${ZDOTDIR:-"${HOME}"}/.zshrc"
        fi
    elif [[ -n "${BASH_VERSION}" ]]; then
        if [[ -f "${HOME}/.bash_profile" ]]; then
            source "${HOME}/.bash_profile"
        elif [[ -f "${HOME}/.profile" ]]; then
            source "${HOME}/.profile"
        fi
    fi
}

function set_proxy() {
    local proxy_host="${1:-"127.0.0.1"}"
    local http_port="${2:-"7890"}"
    local https_port="${3:-"7890"}"
    local ftp_port="${4:-"7890"}"
    local socks_port="${5:-"7891"}"

    if [[ -x "$(command -v /usr/bin/gsettings)" && -n "${DISPLAY}" ]]; then
        /usr/bin/gsettings set org.gnome.system.proxy mode 'manual'
        /usr/bin/gsettings set org.gnome.system.proxy.http host "${proxy_host}"
        /usr/bin/gsettings set org.gnome.system.proxy.http port "${http_port}"
        /usr/bin/gsettings set org.gnome.system.proxy.https host "${proxy_host}"
        /usr/bin/gsettings set org.gnome.system.proxy.https port "${https_port}"
        /usr/bin/gsettings set org.gnome.system.proxy.ftp host "${proxy_host}"
        /usr/bin/gsettings set org.gnome.system.proxy.ftp port "${ftp_port}"
        /usr/bin/gsettings set org.gnome.system.proxy.socks host "${proxy_host}"
        /usr/bin/gsettings set org.gnome.system.proxy.socks port "${socks_port}"
    fi

    export http_proxy="http://${proxy_host}:${http_port}"
    export https_proxy="http://${proxy_host}:${https_port}"
    export ftp_proxy="http://${proxy_host}:${ftp_port}"
    export all_proxy="socks5://${proxy_host}:${socks_port}"
}

function reset_proxy() {
    if [[ -x "$(command -v /usr/bin/gsettings)" && -n "${DISPLAY}" ]]; then
        /usr/bin/gsettings set org.gnome.system.proxy mode 'none'
        /usr/bin/gsettings set org.gnome.system.proxy.http host '127.0.0.1'
        /usr/bin/gsettings set org.gnome.system.proxy.http port 8080
        /usr/bin/gsettings set org.gnome.system.proxy.https host '127.0.0.1'
        /usr/bin/gsettings set org.gnome.system.proxy.https port 0
        /usr/bin/gsettings set org.gnome.system.proxy.ftp host '127.0.0.1'
        /usr/bin/gsettings set org.gnome.system.proxy.ftp port 0
        /usr/bin/gsettings set org.gnome.system.proxy.socks host '127.0.0.1'
        /usr/bin/gsettings set org.gnome.system.proxy.socks port 0
    fi

    unset https_proxy
    unset http_proxy
    unset ftp_proxy
    unset all_proxy
}

function available_cuda_devices() {
    local maxcount="${1:-4}"
    local available="" index memfree memused utilization pids

    while read -r index memfree memused utilization; do
        if ! ((maxcount > 0)); then
            break
        fi
        pids="$(nvidia-smi --id="${index}" --query-compute-apps=pid --format=csv,noheader | paste -sd , -)"
        if [[ -n "${pids}" ]] && (ps -o user -p "${pids}" | tail -n +2 | grep -qvF "${USER}") &&
            ((memused >= 3072 || memfree <= 6144 || utilization >= 20)); then
            continue
        fi
        available="${available:+"${available}",}${index}"
        ((maxcount -= 1))
    done < <(
        nvidia-smi --query-gpu=index,memory.free,memory.used,utilization.gpu --format=csv,noheader,nounits |
            sort -t ',' -k2nr -k4n -k3n -k1nr | tr -d ','
    )

    echo "${available}"
}

function pykill() {
    local pids
    while true; do
        pids="$(pgrep -f -d ' ' -P 1 -U "${USER}" '[Pp]ython3?' || true)"
        if [[ -z "${pids}" ]]; then
            break
        fi
        exec_cmd "ps -o 'pid,user,ppid,pgid,%cpu,%mem,rss,pri,nice,state,time,etime,command' -p ${pids}"
        exec_cmd "kill -KILL ${pids}"
        sleep 1
    done
}

function pull_projects() {
    local base_dirs base_dir proj_dir git_cmd
    local head_hash old_head_hash branch remote push_remote push_remote_hash commit_count
    local last_timestamp timestamp

    # Project directories
    if [[ "$#" -gt 0 ]]; then
        base_dirs=("$@")
    else
        base_dirs=("${HOME}/Projects")
    fi

    timestamp="$(date +"%s")"

    # Fetch and pull
    for base_dir in "${base_dirs[@]}"; do
        while read -r proj_dir; do
            branch="$(git -C "${proj_dir}" branch --show-current)"
            remote="$(git -C "${proj_dir}" config --default "" --get branch."${branch}".remote)"
            if [[ -z "${branch}" || -z "${remote}" ]]; then
                continue
            fi
            git_cmd="git -C \"${proj_dir/#"${HOME}"/"\${HOME}"}\""
            exec_cmd "${git_cmd} fetch --all --prune"
            old_head_hash="$(git -C "${proj_dir}" rev-parse "${branch}")"
            head_hash="$(git -C "${proj_dir}" rev-parse "${remote}/${branch}")"
            if [[ "${head_hash}" != "${old_head_hash}" ]]; then
                # Fast-forward with `git merge --ff-only`. `git pull` would fetch the branch again.
                exec_cmd "${git_cmd} merge --ff-only -- \"${remote}/${branch}\""
                last_timestamp="$(git -C "${proj_dir}" config --default 0 --get gc.lasttimestamp)"
                if ((timestamp - last_timestamp >= 3600 * 24 * 3)); then
                    commit_count="$(git -C "${proj_dir}" rev-list --count --all || echo "0")"
                    commit_count="${commit_count:-0}"
                    if ((commit_count <= 10000 || timestamp - last_timestamp >= 3600 * 24 * 30)); then
                        exec_cmd "${git_cmd} gc --aggressive"
                        git -C "${proj_dir}" config gc.lasttimestamp "${timestamp}" &>/dev/null || true
                    fi
                fi
            fi
            push_remote="$(git -C "${proj_dir}" config --default "" --get branch."${branch}".pushremote)"
            if [[ -n "${push_remote}" ]]; then
                push_remote_hash="$(git -C "${proj_dir}" rev-parse "${push_remote}/${branch}")"
                if [[ "${head_hash}" != "${push_remote_hash}" ]]; then
                    exec_cmd "${git_cmd} push -- \"${push_remote}\" \"${branch}\" || true"
                fi
            fi
        done < <(
            find -L "${base_dir}" -maxdepth 5 -not -empty -type d -name '.git' -prune -exec dirname '{}' ';'
        )
    done
}
EOF

chmod 644 .dotfiles/utilities.sh

# Configurations for Bash
backup_dotfiles .bashrc .dotfiles/.bashrc

if ! grep -qF 'shopt -q login_shell' .bashrc; then
    cat >>.bashrc <<'EOF'

# Always source ~/.bash_profile
if ! shopt -q login_shell; then
    # Include ~/.bash_profile if it exists
    if [[ -f "${HOME}/.bash_profile" ]]; then
        source "${HOME}/.bash_profile"
    elif [[ -f "${HOME}/.profile" ]]; then
        source "${HOME}/.profile"
    fi
fi
EOF
fi

mv -f .bashrc .dotfiles/.bashrc
ln -sf .dotfiles/.bashrc .
chmod 644 .dotfiles/.bashrc

backup_dotfiles .bash_profile .dotfiles/.bash_profile

cat >.dotfiles/.bash_profile <<'EOF'
#
# ~/.bash_profile
#
# See /usr/share/doc/bash/examples/startup-files for examples.
# The files are located in the bash-doc package.

# The default umask is set in /etc/profile; for setting the umask
# for ssh logins, install and configure the libpam-umask package.
# umask 022

# Include /etc/profile if it exists
if [[ -f /etc/profile ]]; then
    source /etc/profile
fi

# If running bash as login shell
if [[ -n "${BASH_VERSION}" ]] && shopt -q login_shell; then
    # Include ~/.bashrc if it exists
    if [[ -f "${HOME}/.bashrc" ]]; then
        source "${HOME}/.bashrc"
    fi
fi

# Set PATH so it includes user's private bin if it exists
if [[ -d "${HOME}/.local/bin" ]]; then
    export PATH="${HOME}/.local/bin${PATH:+:"${PATH}"}"
fi

# Set C_INCLUDE_PATH and CPLUS_INCLUDE_PATH so it includes user's private include if it exists
if [[ -d "${HOME}/.local/include" ]]; then
    export C_INCLUDE_PATH="${HOME}/.local/include${C_INCLUDE_PATH:+:"${C_INCLUDE_PATH}"}"
    export CPLUS_INCLUDE_PATH="${HOME}/.local/include${CPLUS_INCLUDE_PATH:+:"${CPLUS_INCLUDE_PATH}"}"
fi

# Set LIBRARY_PATH and LD_LIBRARY_PATH so it includes user's private lib if it exists
if [[ -d "${HOME}/.local/lib" ]]; then
    export LIBRARY_PATH="${HOME}/.local/lib${LIBRARY_PATH:+:"${LIBRARY_PATH}"}"
    export LD_LIBRARY_PATH="${HOME}/.local/lib${LD_LIBRARY_PATH:+:"${LD_LIBRARY_PATH}"}"
fi
if [[ -d "${HOME}/.local/lib64" ]]; then
    export LIBRARY_PATH="${HOME}/.local/lib64${LIBRARY_PATH:+:"${LIBRARY_PATH}"}"
    export LD_LIBRARY_PATH="${HOME}/.local/lib64${LD_LIBRARY_PATH:+:"${LD_LIBRARY_PATH}"}"
fi

# User specific environment and startup programs
export TERM="xterm-256color"
export LESS="-R -M -i -j5"
export CLICOLOR=1
export LSCOLORS="${LSCOLORS:-"GxFxCxDxBxegedabagaced"}"
GITSTATUS_PROMPT=""
if [[ -f "${HOME}/.dotfiles/gitstatus/gitstatus.prompt.sh" ]]; then
    GITSTATUS_NUM_THREADS=4 source "${HOME}/.dotfiles/gitstatus/gitstatus.prompt.sh"
fi
shopt -s promptvars
PS1='\[\e[1;36m\]\u\[\e[0m\]'                      # cyan user
PS1+='\[\e[0m\]@\[\e[32m\]${HOST:-\H}\[\e[0m\] '   # @ green host
PS1+='\[\e[1;34m\]\w\[\e[0m\]'                     # blue current working directory
PS1+='${GITSTATUS_PROMPT:+ "${GITSTATUS_PROMPT}"}' # git status (requires promptvars option)
PS1+='\n\[\e[1;$((31+!$?))m\]\$\[\e[0m\] '         # green/red (success/error) $/# (normal/root)
PS1+='\[\e]0;\u@\h: \w\a\]'                        # terminal title: user@host: directory
export PS1

# Locale
export LANG="en_US.UTF-8"
export LANGUAGE="en:C"
if [[ -x "$(command -v locale)" ]]; then
    eval "$(LC_ALL="" LC_TIME="C.UTF-8" locale | sed 's/^/export /')"
fi
export LC_ALL="${LANG}"

EOF
cat >>.dotfiles/.bash_profile <<EOF
${HOMEBREW_SETTINGS}

# Conda
# >>> conda initialize >>>
# !! Contents within this block are managed by 'conda init' !!
if __conda_setup="\$(CONDA_REPORT_ERRORS=false "${CONDA_DIR}/bin/conda" shell.bash hook 2>/dev/null)"; then
    eval "\${__conda_setup}"
else
    if [[ -f "${CONDA_DIR}/etc/profile.d/conda.sh" ]]; then
        source "${CONDA_DIR}/etc/profile.d/conda.sh"
    else
        export PATH="${CONDA_DIR}/bin\${PATH:+:"\${PATH}"}"
    fi
fi
unset __conda_setup

# >>> mamba initialize >>>
# !! Contents within this block are managed by 'mamba shell init' !!
export MAMBA_ROOT_PREFIX="${CONDA_DIR}"
export MAMBA_EXE="\${MAMBA_ROOT_PREFIX}/bin/mamba"
if __mamba_setup="\$("\${MAMBA_EXE}" shell hook --shell bash --root-prefix "\${MAMBA_ROOT_PREFIX}" 2>/dev/null)"; then
    eval "\${__mamba_setup}"
else
    alias mamba="\${MAMBA_EXE}"
fi
unset __mamba_setup
# <<< mamba initialize <<<

__CONDA_PREFIX="\${CONDA_PREFIX}"
while [[ -n "\${CONDA_PREFIX}" ]]; do
    conda deactivate
done
# <<< conda initialize <<<

EOF
cat >>.dotfiles/.bash_profile <<'EOF'
# CXX Compilers
export CC="${CC:-"/usr/bin/gcc"}"
export CXX="${CXX:-"/usr/bin/g++"}"
export FC="${FC:-"/usr/bin/gfortran"}"
export OMPI_CC="${CC}" MPICH_CC="${CC}"
export OMPI_CXX="${CXX}" MPICH_CXX="${CXX}"
export OMPI_FC="${FC}" MPICH_FC="${FC}"

# CUDA Toolkit
export CUDA_HOME="${CUDA_HOME:-/usr/local/cuda}"
if [[ -d "${CUDA_HOME}" || -L "${CUDA_HOME}" ]]; then
    export PATH="${CUDA_HOME}/bin${PATH:+:"${PATH}"}"
    export C_INCLUDE_PATH="${CUDA_HOME}/include:${CUDA_HOME}/extras/CUPTI/include${C_INCLUDE_PATH:+:"${C_INCLUDE_PATH}"}"
    export CPLUS_INCLUDE_PATH="${CUDA_HOME}/include:${CUDA_HOME}/extras/CUPTI/include${CPLUS_INCLUDE_PATH:+:"${CPLUS_INCLUDE_PATH}"}"
    export LIBRARY_PATH="${CUDA_HOME}/lib64:${CUDA_HOME}/extras/CUPTI/lib64${LIBRARY_PATH:+:"${LIBRARY_PATH}"}"
    export LD_LIBRARY_PATH="${CUDA_HOME}/lib64:${CUDA_HOME}/extras/CUPTI/lib64${LD_LIBRARY_PATH:+:"${LD_LIBRARY_PATH}"}"
else
    unset CUDA_HOME
fi

# Go
export GOPATH="${GOPATH:-"${HOME}/.go"}"
export GOBIN="${GOBIN:-"${GOPATH}/bin"}"
export PATH="${GOBIN}${PATH:+:"${PATH}"}"

# Rust
if [[ -f "${HOME}/.cargo/env" ]]; then
    source "${HOME}/.cargo/env"
fi

# Ruby
if [[ -x "$(command -v ruby)" && -x "$(command -v gem)" ]]; then
    export RUBYOPT="-W0"
    export PATH="$(ruby -r rubygems -e 'puts Gem.dir')/bin${PATH:+:"${PATH}"}"
    export PATH="$(ruby -r rubygems -e 'puts Gem.user_dir')/bin${PATH:+:"${PATH}"}"
fi

# Perl
eval "$(LC_ALL="C" perl -I"${HOME}/.perl/lib/perl5" -Mlocal::lib="${HOME}/.perl")"

# fzf
if [[ -f "${HOME}/.fzf.bash" ]]; then
    source "${HOME}/.fzf.bash"
fi
if [[ -x "$(command -v fdfind)" ]]; then
    alias fd='fdfind'
    export FZF_DEFAULT_COMMAND="fdfind --type file --follow --hidden --no-ignore-vcs --exclude '.git' --exclude '[Mm]iniforge3' --exclude '[Mm]iniconda3' --exclude '[Aa]naconda3' --color=always"
elif [[ -x "$(command -v fd)" ]]; then
    export FZF_DEFAULT_COMMAND="fd --type file --follow --hidden --no-ignore-vcs --exclude '.git' --exclude '[Mm]iniforge3' --exclude '[Mm]iniconda3' --exclude '[Aa]naconda3' --color=always"
fi
if [[ -n "${FZF_DEFAULT_COMMAND}" ]]; then
    export FZF_CTRL_T_COMMAND="${FZF_DEFAULT_COMMAND}"
fi
if [[ -x "$(command -v batcat)" ]]; then
    alias bat='batcat'
    FZF_PREVIEW_COMMAND="(batcat --color=always {} || highlight -O ansi {} || cat {}) 2>/dev/null | head -100"
else
    FZF_PREVIEW_COMMAND="(bat --color=always {} || highlight -O ansi {} || cat {}) 2>/dev/null | head -100"
fi
export FZF_DEFAULT_OPTS="--height=40% --layout=reverse --ansi --preview='${FZF_PREVIEW_COMMAND}'"

# eza
if [[ -x "$(command -v eza)" ]]; then
    alias ls='eza --header --group-directories-first --group --binary --time-style="+%Y-%m-%d %H:%M:%S" --color=auto --classify=auto --icons=never --git'
fi

# bat
export BAT_THEME="Monokai Extended"

# nvitop
if [[ -x "$(command -v uvx)" ]]; then
    alias nvitop='uvx nvitop'
fi

# Conda
if [[ -n "${__CONDA_PREFIX}" ]]; then
    conda activate "${__CONDA_PREFIX}"
fi
unset __CONDA_PREFIX

# Remove duplicate entries
function __remove_duplicate() {
    local sep name value
    sep="$1"
    shift
    while [[ "$#" -gt 0 ]]; do
        name="$1"
        shift
        if [[ -z "${name}" ]]; then
            break
        fi
        value="$(
            eval "printf \"%s%s\" \"\$${name}\" \"${sep}\"" |
                /usr/bin/awk -v RS="${sep}" 'BEGIN { idx = 0; }
                { if (!(exists[$0]++)) printf("%s%s", (!(idx++) ? "" : RS), $0); }'
        )"
        if [[ -n "${value}" ]]; then
            export "${name}"="${value}"
        else
            unset "${name}"
        fi
    done
}
__remove_duplicate ':' PATH
__remove_duplicate ':' {C,CPLUS}_INCLUDE_PATH
__remove_duplicate ':' {,LD_}LIBRARY_PATH
unset -f __remove_duplicate

# Utilities
if [[ -f "${HOME}/.dotfiles/utilities.sh" ]]; then
    source "${HOME}/.dotfiles/utilities.sh"
fi

# Bash completion
if [[ -r "${HOMEBREW_PREFIX}/etc/profile.d/bash_completion.sh" ]]; then
    source "${HOMEBREW_PREFIX}/etc/profile.d/bash_completion.sh"
elif [[ -r "/etc/profile.d/bash_completion.sh" ]]; then
    source "/etc/profile.d/bash_completion.sh"
elif [[ -r "/usr/share/bash-completion/bash_completion" ]]; then
    source "/usr/share/bash-completion/bash_completion"
elif [[ -r "/etc/bash_completion" ]]; then
    source "/etc/bash_completion"
fi
EOF

ln -sf .dotfiles/.bash_profile .
chmod 644 .dotfiles/.bash_profile

# Configurations for Vim
backup_dotfiles .vimrc .dotfiles/.vimrc

cat >.dotfiles/.vimrc <<'EOF'
set nocompatible
set backspace=indent,eol,start
syntax on
set showmode
set fileformats=unix,dos
set encoding=utf-8
filetype plugin indent on
set completeopt=menu,preview,longest
set autoindent
set smartindent
set smarttab
set tabstop=4
set shiftwidth=4
set expandtab
set list
set listchars=tab:»\ ,trail:·
set conceallevel=2
set concealcursor=""
set number
set ruler
set colorcolumn=80,100,120,140
set cursorline
set foldenable
set foldmethod=indent
set foldlevel=10
set scrolloff=3
set sidescroll=10
set linebreak
set nowrap
set whichwrap=b,s,<,>,[,]
set showmatch
set hlsearch
execute 'nohlsearch'
set incsearch
set ignorecase
set smartcase
set autochdir
set visualbell
set autoread
set updatetime=200
set showcmd
set wildmenu
set wildmode=longest:list,full
set completeopt=longest,menu
set background=dark
set t_Co=256
set guifont=DejaVuSansM\ Nerd\ Font\ Mono\ 12
colorscheme monokai

if has('mouse')
    set mouse=a
endif
if &term =~ 'xterm'
    let &t_SI = "\<Esc>]50;CursorShape=1\x7"
    let &t_SR = "\<Esc>]50;CursorShape=2\x7"
    let &t_EI = "\<Esc>]50;CursorShape=0\x7"
endif

autocmd GUIEnter * set lines=50 columns=160

autocmd GUIEnter * set spell spelllang=en_us

autocmd BufReadPost * if line("'\"") > 1 && line("'\"") <= line("$") | execute "normal! g'\"" | endif
autocmd BufWritePre,FileWritePre * RemoveTrailingSpaces

let g:tex_flavor = 'latex'
autocmd Filetype sh,zsh,gitconfig,c,cpp,make,go set noexpandtab
autocmd Filetype text,markdown,rst,asciidoc,tex set wrap
autocmd FileType vim,tex let b:autoformat_autoindent = 0
autocmd FileType gitcommit set colorcolumn=50,72,80,100,120,140

let g:NERDTreeMouseMode = 2
let g:NERDTreeShowBookmarks = 1
let g:NERDTreeShowFiles = 1
let g:NERDTreeShowHidden = 1
let g:NERDTreeShowLineNumbers = 0
let g:NERDTreeWinPos = 'left'
let g:NERDTreeWinSize = 31
let g:NERDTreeNotificationThreshold = 200
let g:NERDTreeAutoToggleEnabled = (!&diff && argc() > 0)
let s:NERDTreeClosedByResizing = 1
function s:NERDTreeAutoToggle(minbufwidth)
    if g:NERDTreeAutoToggleEnabled && !(exists('b:NERDTree') && b:NERDTree.isTabTree())
        let NERDTreeIsOpen = (g:NERDTree.ExistsForTab() && g:NERDTree.IsOpen())
        let width = winwidth('%')
        let numberwidth = ((&number || &relativenumber) ? max([&numberwidth, strlen(line('$')) + 1]) : 0)
        let signwidth = ((&signcolumn == 'yes' || &signcolumn == 'auto') ? 2 : 0)
        let foldwidth = &foldcolumn
        let bufwidth = width - numberwidth - foldwidth - signwidth
        if bufwidth >= a:minbufwidth + (g:NERDTreeWinSize + 1) * (1 - NERDTreeIsOpen)
            if !NERDTreeIsOpen && s:NERDTreeClosedByResizing
                if str2nr(system('find "' . getcwd() . '" -mindepth 1 -maxdepth 1 | wc -l')) <= g:NERDTreeNotificationThreshold
                    NERDTree
                    wincmd p
                    let s:NERDTreeClosedByResizing = 0
                endif
            endif
        elseif NERDTreeIsOpen && !s:NERDTreeClosedByResizing
            NERDTreeClose
            let s:NERDTreeClosedByResizing = 1
        endif
    endif
endfunction
autocmd VimEnter,VimResized * call s:NERDTreeAutoToggle(80)
autocmd BufEnter * if winnr('$') == 1 && (exists('b:NERDTree') && b:NERDTree.isTabTree()) | quit | endif

let g:airline#extensions#tabline#enabled = 1

let g:bufferline_echo = 0

let g:undotree_WindowLayout = 3

if &diff
    let &diffexpr = 'EnhancedDiff#Diff("git diff", "--diff-algorithm=histogram")'
endif
let g:DirDiffExcludes = ".git,.svn,.hg,CVS,.idea,.*.swp,*.pyc,__pycache__"
autocmd VimResized * if &diff | wincmd = | endif

let g:indentLine_char_list = ['|', '¦', '┆', '┊']

let g:fzf_buffers_jump = 1
let g:fzf_commits_log_options = '--graph --color=always --format="%C(auto)%h%d %s %C(black)%C(bold)%cr"'
let g:fzf_tags_command = 'ctags -R'
let g:fzf_commands_expect = 'alt-enter,ctrl-x'

let g:indentLine_setConceal = 0

let g:rainbow_active = 1

set statusline+=%#warningmsg#
set statusline+=%{SyntasticStatuslineFlag()}
set statusline+=%*
let g:syntastic_always_populate_loc_list = 1
let g:syntastic_auto_loc_list = 1
let g:syntastic_loc_list_height = 5
let g:syntastic_check_on_wq = 0
autocmd GUIEnter * let g:syntastic_check_on_open = 1

let g:vim_markdown_folding_disabled = 1
if !exists('${SSH_CONNECTION}')
    let g:mkdp_auto_start = 1
endif

call plug#begin('~/.vim/plugged')
    Plug 'flazz/vim-colorschemes'
    Plug 'mhinz/vim-startify'
    Plug 'preservim/nerdtree'
    Plug 'preservim/nerdcommenter'
    Plug 'Xuyuanp/nerdtree-git-plugin'
    Plug 'tiagofumo/vim-nerdtree-syntax-highlight'
    Plug 'ryanoasis/vim-devicons'
    Plug 'vim-airline/vim-airline'
    Plug 'vim-airline/vim-airline-themes'
    Plug 'bling/vim-bufferline'
    Plug 'chrisbra/vim-diff-enhanced'
    Plug 'will133/vim-dirdiff'
    Plug 'yggdroot/indentline'
    Plug 'editorconfig/editorconfig-vim'
    Plug 'luochen1990/rainbow'
    Plug 'jaxbot/semantic-highlight.vim'
    Plug 'chrisbra/Colorizer'
    Plug 'jiangmiao/auto-pairs'
    Plug 'tpope/vim-surround'
    Plug 'mg979/vim-visual-multi'
    Plug 'tpope/vim-unimpaired'
    Plug 'tpope/vim-endwise'
    Plug 'mbbill/undotree'
    Plug 'airblade/vim-gitgutter'
    Plug 'tpope/vim-fugitive'
    Plug 'junegunn/fzf', { 'dir': '~/.fzf' }
    Plug 'junegunn/fzf.vim'
    Plug 'vim-autoformat/vim-autoformat'
    Plug 'vim-syntastic/syntastic'
    Plug 'github/copilot.vim'
    Plug 'honza/vim-snippets'
    Plug 'PProvost/vim-ps1'
    Plug 'elzr/vim-json'
    Plug 'godlygeek/tabular'
    Plug 'plasticboy/vim-markdown'
    Plug 'iamcco/markdown-preview.nvim'
    Plug 'lervag/vimtex'
call plug#end()
EOF

ln -sf .dotfiles/.vimrc .
chmod 644 .dotfiles/.vimrc

# Add Vim Monokai color theme
mkdir -p .vim/colors

cat >.vim/colors/monokai.vim <<'EOF'
" Vim color file
" Converted from Textmate theme Monokai using Coloration v0.3.2 (http://github.com/sickill/coloration)

set background=dark
highlight clear

if exists("syntax_on")
  syntax reset
endif

set t_Co=256
let g:colors_name = "monokai"

highlight Cursor                       ctermfg=235  ctermbg=231  cterm=NONE         guifg=#272822 guibg=#F8F8F0 gui=NONE
highlight Visual                       ctermfg=NONE ctermbg=59   cterm=NONE         guifg=NONE    guibg=#49483E gui=NONE
highlight CursorLine                   ctermfg=NONE ctermbg=237  cterm=NONE         guifg=NONE    guibg=#3C3D37 gui=NONE
highlight CursorColumn                 ctermfg=NONE ctermbg=237  cterm=NONE         guifg=NONE    guibg=#3C3D37 gui=NONE
highlight ColorColumn                  ctermfg=NONE ctermbg=237  cterm=NONE         guifg=NONE    guibg=#3C3D37 gui=NONE
highlight LineNr                       ctermfg=102  ctermbg=237  cterm=NONE         guifg=#90908A guibg=#3C3D37 gui=NONE
highlight VertSplit                    ctermfg=241  ctermbg=241  cterm=NONE         guifg=#64645E guibg=#64645E gui=NONE
highlight MatchParen                   ctermfg=197  ctermbg=NONE cterm=underline    guifg=#F92672 guibg=NONE    gui=underline
highlight StatusLine                   ctermfg=231  ctermbg=241  cterm=bold         guifg=#F8F8F2 guibg=#64645E gui=bold
highlight StatusLineNC                 ctermfg=231  ctermbg=241  cterm=NONE         guifg=#F8F8F2 guibg=#64645E gui=NONE
highlight Pmenu                        ctermfg=NONE ctermbg=238  cterm=NONE         guifg=NONE    guibg=#35342D gui=NONE
highlight PmenuSel                     ctermfg=NONE ctermbg=59   cterm=NONE         guifg=NONE    guibg=#49483E gui=NONE
highlight IncSearch       term=reverse ctermfg=193  ctermbg=16   cterm=reverse      guifg=#C4BE89 guibg=#000000 gui=reverse
highlight Search          term=reverse ctermfg=231  ctermbg=24   cterm=NONE         guifg=#F8F8F2 guibg=#204A87 gui=NONE
highlight Directory                    ctermfg=141  ctermbg=NONE cterm=NONE         guifg=#AE81FF guibg=NONE    gui=NONE
highlight Folded                       ctermfg=242  ctermbg=235  cterm=NONE         guifg=#75715E guibg=#272822 gui=NONE
highlight SignColumn                   ctermfg=NONE ctermbg=237  cterm=NONE         guifg=NONE    guibg=#3C3D37 gui=NONE
highlight Normal                       ctermfg=231  ctermbg=235  cterm=NONE         guifg=#F8F8F2 guibg=#272822 gui=NONE
highlight Boolean                      ctermfg=141  ctermbg=NONE cterm=NONE         guifg=#AE81FF guibg=NONE    gui=NONE
highlight Character                    ctermfg=141  ctermbg=NONE cterm=NONE         guifg=#AE81FF guibg=NONE    gui=NONE
highlight Comment                      ctermfg=242  ctermbg=NONE cterm=NONE         guifg=#75715E guibg=NONE    gui=NONE
highlight Conditional                  ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight Constant                     ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight Define                       ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight DiffAdd                      ctermfg=231  ctermbg=64   cterm=bold         guifg=#F8F8F2 guibg=#46830C gui=bold
highlight DiffDelete                   ctermfg=88   ctermbg=NONE cterm=NONE         guifg=#8B0807 guibg=NONE    gui=NONE
highlight DiffChange                   ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=#F8F8F2 guibg=#243955 gui=NONE
highlight DiffText                     ctermfg=231  ctermbg=24   cterm=bold         guifg=#F8F8F2 guibg=#204A87 gui=bold
highlight ErrorMsg                     ctermfg=231  ctermbg=197  cterm=NONE         guifg=#F8F8F0 guibg=#F92672 gui=NONE
highlight WarningMsg                   ctermfg=231  ctermbg=197  cterm=NONE         guifg=#F8F8F0 guibg=#F92672 gui=NONE
highlight Float                        ctermfg=141  ctermbg=NONE cterm=NONE         guifg=#AE81FF guibg=NONE    gui=NONE
highlight Function                     ctermfg=148  ctermbg=NONE cterm=NONE         guifg=#A6E22E guibg=NONE    gui=NONE
highlight Identifier                   ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=italic
highlight Keyword                      ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight Label                        ctermfg=186  ctermbg=NONE cterm=NONE         guifg=#E6DB74 guibg=NONE    gui=NONE
highlight NonText                      ctermfg=59   ctermbg=236  cterm=NONE         guifg=#49483E guibg=#31322C gui=NONE
highlight Number                       ctermfg=141  ctermbg=NONE cterm=NONE         guifg=#AE81FF guibg=NONE    gui=NONE
highlight Operator                     ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight PreProc                      ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight Special                      ctermfg=231  ctermbg=NONE cterm=NONE         guifg=#F8F8F2 guibg=NONE    gui=NONE
highlight SpecialComment               ctermfg=242  ctermbg=NONE cterm=NONE         guifg=#75715E guibg=NONE    gui=NONE
highlight SpecialKey                   ctermfg=59   ctermbg=236  cterm=NONE         guifg=#49483E guibg=#2C2D27 gui=NONE
highlight Statement                    ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight StorageClass                 ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=italic
highlight String                       ctermfg=186  ctermbg=NONE cterm=NONE         guifg=#E6DB74 guibg=NONE    gui=NONE
highlight Tag                          ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight Title                        ctermfg=231  ctermbg=NONE cterm=bold         guifg=#F8F8F2 guibg=NONE    gui=bold
highlight Todo                         ctermfg=95   ctermbg=NONE cterm=inverse,bold guifg=#75715E guibg=NONE    gui=inverse,bold
highlight Type                         ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight Underlined                   ctermfg=NONE ctermbg=NONE cterm=underline    guifg=NONE    guibg=NONE    gui=underline
highlight rubyClass                    ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight rubyFunction                 ctermfg=148  ctermbg=NONE cterm=NONE         guifg=#A6E22E guibg=NONE    gui=NONE
highlight rubyInterpolationDelimiter   ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight rubySymbol                   ctermfg=141  ctermbg=NONE cterm=NONE         guifg=#AE81FF guibg=NONE    gui=NONE
highlight rubyConstant                 ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=italic
highlight rubyStringDelimiter          ctermfg=186  ctermbg=NONE cterm=NONE         guifg=#E6DB74 guibg=NONE    gui=NONE
highlight rubyBlockParameter           ctermfg=208  ctermbg=NONE cterm=NONE         guifg=#FD971F guibg=NONE    gui=italic
highlight rubyInstanceVariable         ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight rubyInclude                  ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight rubyGlobalVariable           ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight rubyRegexp                   ctermfg=186  ctermbg=NONE cterm=NONE         guifg=#E6DB74 guibg=NONE    gui=NONE
highlight rubyRegexpDelimiter          ctermfg=186  ctermbg=NONE cterm=NONE         guifg=#E6DB74 guibg=NONE    gui=NONE
highlight rubyEscape                   ctermfg=141  ctermbg=NONE cterm=NONE         guifg=#AE81FF guibg=NONE    gui=NONE
highlight rubyControl                  ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight rubyClassVariable            ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight rubyOperator                 ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight rubyException                ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight rubyPseudoVariable           ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight rubyRailsUserClass           ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=italic
highlight rubyRailsARAssociationMethod ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=NONE
highlight rubyRailsARMethod            ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=NONE
highlight rubyRailsRenderMethod        ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=NONE
highlight rubyRailsMethod              ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=NONE
highlight erubyDelimiter               ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight erubyComment                 ctermfg=95   ctermbg=NONE cterm=NONE         guifg=#75715E guibg=NONE    gui=NONE
highlight erubyRailsMethod             ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=NONE
highlight htmlTag                      ctermfg=148  ctermbg=NONE cterm=NONE         guifg=#A6E22E guibg=NONE    gui=NONE
highlight htmlEndTag                   ctermfg=148  ctermbg=NONE cterm=NONE         guifg=#A6E22E guibg=NONE    gui=NONE
highlight htmlTagName                  ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight htmlArg                      ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight htmlSpecialChar              ctermfg=141  ctermbg=NONE cterm=NONE         guifg=#AE81FF guibg=NONE    gui=NONE
highlight javaScriptFunction           ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=italic
highlight javaScriptRailsFunction      ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=NONE
highlight javaScriptBraces             ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight yamlKey                      ctermfg=197  ctermbg=NONE cterm=NONE         guifg=#F92672 guibg=NONE    gui=NONE
highlight yamlAnchor                   ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight yamlAlias                    ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
highlight yamlDocumentHeader           ctermfg=186  ctermbg=NONE cterm=NONE         guifg=#E6DB74 guibg=NONE    gui=NONE
highlight cssURL                       ctermfg=208  ctermbg=NONE cterm=NONE         guifg=#FD971F guibg=NONE    gui=italic
highlight cssFunctionName              ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=NONE
highlight cssColor                     ctermfg=141  ctermbg=NONE cterm=NONE         guifg=#AE81FF guibg=NONE    gui=NONE
highlight cssPseudoClassId             ctermfg=148  ctermbg=NONE cterm=NONE         guifg=#A6E22E guibg=NONE    gui=NONE
highlight cssClassName                 ctermfg=148  ctermbg=NONE cterm=NONE         guifg=#A6E22E guibg=NONE    gui=NONE
highlight cssValueLength               ctermfg=141  ctermbg=NONE cterm=NONE         guifg=#AE81FF guibg=NONE    gui=NONE
highlight cssCommonAttr                ctermfg=81   ctermbg=NONE cterm=NONE         guifg=#66D9EF guibg=NONE    gui=NONE
highlight cssBraces                    ctermfg=NONE ctermbg=NONE cterm=NONE         guifg=NONE    guibg=NONE    gui=NONE
EOF

# Install Vim-Plug plugin manager
if [[ ! -f "${HOME}/.vim/autoload/plug.vim" ]]; then
    exec_cmd 'curl -fL#o "${HOME}/.vim/autoload/plug.vim" --create-dirs \
        https://github.com/junegunn/vim-plug/raw/HEAD/plug.vim'
fi

# Install Vim plugins
if [[ -x "$(command -v vim)" ]]; then
    exec_cmd 'vim -c "PlugUpgrade | PlugInstall | PlugUpdate | sleep 5 | quitall"'
    if [[ ! -f "${HOME}/.vim/plugged/markdown-preview.nvim/app/bin/markdown-preview-linux" ]]; then
        exec_cmd '(cd "${HOME}/.vim/plugged/markdown-preview.nvim/app" && ./install.sh)'
    fi
fi

# Configurations for tmux
backup_dotfiles .tmux.conf .dotfiles/.tmux.conf \
    .tmux.conf.local .dotfiles/.tmux.conf.local \
    .tmux.conf.user .dotfiles/.tmux.conf.user

cat >.dotfiles/.tmux.conf.user <<'EOF'
# Set default terminal
set-option -gs default-terminal "tmux-256color"
if-shell -F '#{>=:#{version},3.2}' \
    'set-option -gsa terminal-features ",*-256color:RGB"' \
    'set-option -gsa terminal-overrides ",*-256color:Tc"'
set-option -gs default-command 'REALHOME="$(cd "${HOME}" && pwd -P 2>/dev/null || echo "${HOME}")"; [[ -n "${REALHOME}" && "${REALHOME}" != "${HOME}" && "${PWD}/" == "${REALHOME}/"* ]] && cd "${PWD/#"${REALHOME}"/"${HOME}"}"; P10K_LEAN_STYLE=true exec "${SHELL}"'
set-environment -g LANG "C.UTF-8"
set-environment -g LC_ALL "C.UTF-8"
set-option -ga update-environment " DISPLAY SSH_AUTH_SOCK XAUTHORITY WAYLAND_DISPLAY XDG_RUNTIME_DIR"

# Automatically set window title
set-option -gs automatic-rename on
set-option -gs set-titles on
set-option -gs base-index 1
set-option -gs pane-base-index 1

# Miscellaneous
set-option -gs -q utf8 on
set-option -gs status-keys vi
set-option -gs mode-keys vi
set-option -gs history-limit 100000

set-option -gs mouse on
set-option -gs monitor-activity on
set-option -gs visual-activity on
set-option -gs visual-bell off
set-option -gs repeat-time 1000

# Add second prefix key
set-option -gs prefix2 C-a
bind-key C-a send-prefix -2

# Split window
bind-key | split-window -h
bind-key - split-window -v
bind-key H split-window -h
bind-key V split-window -v

# Vim style pane selection
bind-key h select-pane -L
bind-key j select-pane -D
bind-key k select-pane -U
bind-key l select-pane -R

# Use Alt-vim keys without prefix key to switch panes
bind-key -n M-h select-pane -L
bind-key -n M-j select-pane -D
bind-key -n M-k select-pane -U
bind-key -n M-l select-pane -R

# Use Alt-vim keys to resize panes
bind-key -r M-j resize-pane -D 5
bind-key -r M-k resize-pane -U 5
bind-key -r M-h resize-pane -L 5
bind-key -r M-l resize-pane -R 5

# Use Ctrl-vim keys to resize panes
bind-key -r C-j resize-pane -D
bind-key -r C-k resize-pane -U
bind-key -r C-h resize-pane -L
bind-key -r C-l resize-pane -R

# Use Alt-arrow keys without prefix key to switch panes
bind-key -n M-Left select-pane -L
bind-key -n M-Right select-pane -R
bind-key -n M-Up select-pane -U
bind-key -n M-Down select-pane -D

# Use Alt-arrow keys to resize panes
bind-key -r M-Left resize-pane -L 5
bind-key -r M-Right resize-pane -R 5
bind-key -r M-Up resize-pane -U 5
bind-key -r M-Down resize-pane -D 5

# Use Ctrl-arrow keys to resize panes
bind-key -r C-Left resize-pane -L
bind-key -r C-Right resize-pane -R
bind-key -r C-Up resize-pane -U
bind-key -r C-Down resize-pane -D

# Use Shift-arrow keys without prefix key to switch windows
bind-key -n S-Left previous-window
bind-key -n S-Right next-window

# Reload tmux config
bind-key r source-file ~/.tmux.conf \; display-message "tmux.conf reloaded"
EOF

exec_cmd 'wget -N -P "${HOME}/.dotfiles" https://github.com/gpakosz/.tmux/raw/HEAD/.tmux.conf{,.local}'
ln -sf .dotfiles/.tmux.conf .
ln -sf .dotfiles/.tmux.conf.local .
chmod 644 .dotfiles/.tmux.conf .dotfiles/.tmux.conf.local .dotfiles/.tmux.conf.user

sed -i 's/tmux_conf_theme_pane_border="$tmux_conf_theme_colour_2"/tmux_conf_theme_pane_border="$tmux_conf_theme_colour_3"/g' .dotfiles/.tmux.conf.local
sed -i 's/tmux_conf_copy_to_os_clipboard=false/tmux_conf_copy_to_os_clipboard=true/g' .dotfiles/.tmux.conf.local
if ! grep -qF 'source-file -q ~/.dotfiles/.tmux.conf.user' .dotfiles/.tmux.conf.local; then
    cat >>.dotfiles/.tmux.conf.local <<'EOF'

source-file -q ~/.dotfiles/.tmux.conf.user
EOF
fi

# Configurations for Gitignore
backup_dotfiles .gitignore_global .dotfiles/.gitignore_global

TWO_CR=$'\r\r'
cat >.dotfiles/.gitignore_global <<EOF
##### macOS.gitignore #####
# General
.DS_Store
.AppleDouble
.LSOverride

# Icon must end with two \\r
Icon${TWO_CR}

# Thumbnails
._*

# Files that might appear in the root of a volume
.DocumentRevisions-V100
.fseventsd
.Spotlight-V100
.TemporaryItems
.Trashes
.VolumeIcon.icns
.com.apple.timemachine.donotpresent

# Directories potentially created on remote AFP share
.AppleDB
.AppleDesktop
Network Trash Folder
Temporary Items
.apdisk


EOF
cat >>.dotfiles/.gitignore_global <<'EOF'
##### Linux.gitignore #####
*~

# Temporary files which can be created if a process still has a handle open of a deleted file
.fuse_hidden*

# KDE directory preferences
.directory

# Linux trash folder which might appear on any partition or disk
.Trash-*

# .nfs files are created when an open file is removed but is still being accessed
.nfs*


##### Windows.gitignore #####
# Windows thumbnail cache files
Thumbs.db
Thumbs.db:encryptable
ehthumbs.db
ehthumbs_vista.db

# Dump file
*.stackdump

# Folder config file
[Dd]esktop.ini

# Recycle Bin used on file shares
$RECYCLE.BIN/

# Windows Installer files
*.cab
*.msi
*.msix
*.msm
*.msp

# Windows shortcuts
*.lnk


##### Archives.gitignore #####
# It's better to unpack these files and commit the raw source because
# git has its own built in compression methods.
*.7z
*.jar
*.rar
*.zip
*.gz
*.gzip
*.tgz
*.bzip
*.bzip2
*.bz2
*.xz
*.lzma
*.cab
*.xar

# Packing-only formats
*.iso
*.tar

# Package management formats
*.dmg
*.xpi
*.gem
*.egg
*.deb
*.rpm
*.msi
*.msm
*.msp
*.txz


##### Xcode.gitignore #####
# Xcode
#
# gitignore contributors: remember to update Global/Xcode.gitignore, Objective-C.gitignore & Swift.gitignore

## User settings
xcuserdata/

## Compatibility with Xcode 8 and earlier (ignoring not required starting Xcode 9)
*.xcscmblueprint
*.xccheckout

## Compatibility with Xcode 3 and earlier (ignoring not required starting Xcode 4)
build/
DerivedData/
*.moved-aside
*.pbxuser
!default.pbxuser
*.mode1v3
!default.mode1v3
*.mode2v3
!default.mode2v3
*.perspectivev3
!default.perspectivev3

## Gcc Patch
/*.gcno


##### JetBrains.gitignore #####
# Covers JetBrains IDEs: IntelliJ, RubyMine, PhpStorm, AppCode, PyCharm, CLion, Android Studio and WebStorm
# Reference: https://intellij-support.jetbrains.com/hc/en-us/articles/206544839

# User settings
.idea/*

# User-specific stuff
.idea/**/workspace.xml
.idea/**/tasks.xml
.idea/**/usage.statistics.xml
.idea/**/dictionaries
.idea/**/shelf

# Generated files
.idea/**/contentModel.xml

# Sensitive or high-churn files
.idea/**/dataSources/
.idea/**/dataSources.ids
.idea/**/dataSources.local.xml
.idea/**/sqlDataSources.xml
.idea/**/dynamic.xml
.idea/**/uiDesigner.xml
.idea/**/dbnavigator.xml

# Gradle
.idea/**/gradle.xml
.idea/**/libraries

# Gradle and Maven with auto-import
# When using Gradle or Maven with auto-import, you should exclude module files,
# since they will be recreated, and may cause churn. Uncomment if using
# auto-import.
# .idea/artifacts
# .idea/compiler.xml
# .idea/jarRepositories.xml
# .idea/modules.xml
# .idea/*.iml
# .idea/modules
# *.iml
# *.ipr

# CMake
cmake-build-*/

# Mongo Explorer plugin
.idea/**/mongoSettings.xml

# File-based project format
*.iws

# IntelliJ
out/

# mpeltonen/sbt-idea plugin
.idea_modules/

# JIRA plugin
atlassian-ide-plugin.xml

# Cursive Clojure plugin
.idea/replstate.xml

# Crashlytics plugin (for Android Studio and IntelliJ)
com_crashlytics_export_strings.xml
crashlytics.properties
crashlytics-build.properties
fabric.properties

# Editor-based Rest Client
.idea/httpRequests

# Android studio 3.1+ serialized cache file
.idea/caches/build_file_checksums.ser


##### VisualStudioCode.gitignore #####
.vscode/*
# !.vscode/settings.json
# !.vscode/tasks.json
# !.vscode/launch.json
!.vscode/extensions.json
*.code-workspace

# Local History for Visual Studio Code
.history/


##### Vim.gitignore #####
# Swap
.*.s[a-v][a-z]
!*.svg  # comment out if you don't need vector files
.*.sw[a-p]
.s[a-rt-v][a-z]
.ss[a-gi-z]
.sw[a-p]

# Session
Session.vim
Sessionx.vim

# Temporary
.netrwhist
*~
# Auto-generated tag files
tags
# Persistent undo
[._]*.un~
EOF

ln -sf .dotfiles/.gitignore_global .
chmod 644 .dotfiles/.gitignore_global

# Configurations for Conda
backup_dotfiles .condarc .dotfiles/.condarc

cat >.dotfiles/.condarc <<'EOF'
auto_activate_base: false
auto_update_conda: true

channels:
  - conda-forge
default_channels: []
EOF
if [[ -n "${SET_MIRRORS}" ]]; then
    cat >>.dotfiles/.condarc <<'EOF'
custom_channels:
  conda-forge: https://mirrors.cernet.edu.cn/anaconda/cloud
  pytorch: https://mirrors.cernet.edu.cn/anaconda/cloud
  nvidia: https://mirrors.cernet.edu.cn/anaconda-extra/cloud
  msys2: https://mirrors.cernet.edu.cn/anaconda/cloud
  bioconda: https://mirrors.cernet.edu.cn/anaconda/cloud
  menpo: https://mirrors.cernet.edu.cn/anaconda/cloud
  simpleitk: https://mirrors.cernet.edu.cn/anaconda/cloud
mirrored_channels:
  conda-forge:
    - https://mirrors.cernet.edu.cn/anaconda/cloud/conda-forge
EOF
fi
cat >>.dotfiles/.condarc <<'EOF'
channel_priority: flexible

ssl_verify: true
show_channel_urls: false
report_errors: false

force_reinstall: true
create_default_packages:
  - pip
  - ipython
  - ipdb
  - jupyter
  - jupyterlab
  - jupyter-lsp
  - jupyterlab-lsp
  - numpy
  - matplotlib-base
  - pandas
  - rich
  - tqdm
  - ruff
  - isort
  - pre-commit

# vim: filetype=yaml tabstop=2 shiftwidth=2 expandtab
EOF

ln -sf .dotfiles/.condarc .
chmod 644 .dotfiles/.condarc

# Install Miniforge
if [[ ! -x "${CONDA_BASE_PREFIX}/condabin/conda" ]]; then
    MINIFORGE_INSTALLER="Miniforge3-Linux-$(uname -m).sh"
    if [[ -n "${SET_MIRRORS}" ]]; then
        MINIFORGE_URL="https://mirrors.cernet.edu.cn/github-release/conda-forge/miniforge/LatestRelease"
    else
        MINIFORGE_URL="https://github.com/conda-forge/miniforge/releases/latest/download"
    fi
    exec_cmd "wget -N -P \"${TMP_DIR}\" \"${MINIFORGE_URL}/${MINIFORGE_INSTALLER}\"" &&
        exec_cmd "/bin/bash \"${TMP_DIR}/${MINIFORGE_INSTALLER}\" -b -p \"${CONDA_DIR}\""
fi

if [[ -x "${CONDA_BASE_PREFIX}/condabin/conda" ]]; then
    # Install Conda packages
    export PATH="${CONDA_BASE_PREFIX}/condabin${PATH:+:"${PATH}"}"
    source "${CONDA_BASE_PREFIX}/etc/profile.d/conda.sh"
    source "${CONDA_BASE_PREFIX}/bin/activate"
    if "${CONDA_BASE_PREFIX}/condabin/conda" self update --help 2>/dev/null | grep -q -- '--yes'; then
        exec_cmd "CONDA_CHANNEL_PRIORITY=disabled \"${CONDA_DIR}/condabin/conda\""' self update --yes'
        exec_cmd "\"${CONDA_DIR}/condabin/conda\""' install --update-specs mamba --name=base --yes'
    else
        exec_cmd "\"${CONDA_DIR}/condabin/conda\""' update conda --name=base --yes'
        exec_cmd "\"${CONDA_DIR}/condabin/conda\""' install mamba --name=base --yes'
        exec_cmd "\"${CONDA_DIR}/condabin/conda\""' update conda mamba --name=base --yes'
    fi
    exec_cmd "\"${CONDA_DIR}/condabin/conda\""' install pip ipython ipdb \
    jupyter jupyterlab jupyter-lsp jupyterlab-lsp \
    numpy matplotlib-base pandas rich tqdm \
    ruff isort pre-commit --name=base --yes'
    exec_cmd "\"${CONDA_DIR}/condabin/conda\""' clean --all --yes'
    if [[ -n "${SET_MIRRORS}" ]]; then
        exec_cmd "\"${CONDA_DIR}/condabin/conda\" run --name=base pip config set global.index-url https://mirrors.cernet.edu.cn/pypi/web/simple"
    fi

    # Add Conda Environment Initialization Script
    mkdir -p "${CONDA_BASE_PREFIX}/etc"

    cat >"${CONDA_BASE_PREFIX}/etc/init-envs.sh" <<'EOF'
#!/usr/bin/env bash

while read -r env CONDA_PREFIX; do
    echo "${env} ${CONDA_PREFIX}"

    mkdir -p "${CONDA_PREFIX}/etc/conda/activate.d"
    mkdir -p "${CONDA_PREFIX}/etc/conda/deactivate.d"

    if [[ ! -f "${CONDA_PREFIX}/etc/conda/activate.d/env-vars.sh" ]]; then
        # Create hook script on conda activate
        cat >"${CONDA_PREFIX}/etc/conda/activate.d/env-vars.sh" <<'EOS'
#!/usr/bin/env bash

export CONDA_C_INCLUDE_PATH_BACKUP="${C_INCLUDE_PATH}"
export CONDA_CPLUS_INCLUDE_PATH_BACKUP="${CPLUS_INCLUDE_PATH}"
export CONDA_LIBRARY_PATH_BACKUP="${LIBRARY_PATH}"
export CONDA_LD_LIBRARY_PATH_BACKUP="${LD_LIBRARY_PATH}"
export CONDA_CMAKE_PREFIX_PATH_BACKUP="${CMAKE_PREFIX_PATH}"
export CONDA_PKG_CONFIG_PATH_BACKUP="${PKG_CONFIG_PATH}"
export CONDA_CUDA_HOME_BACKUP="${CUDA_HOME}"

export C_INCLUDE_PATH="${CONDA_PREFIX}/include${C_INCLUDE_PATH:+:"${C_INCLUDE_PATH}"}"
export CPLUS_INCLUDE_PATH="${CONDA_PREFIX}/include${CPLUS_INCLUDE_PATH:+:"${CPLUS_INCLUDE_PATH}"}"
export LIBRARY_PATH="${CONDA_PREFIX}/lib${LIBRARY_PATH:+:"${LIBRARY_PATH}"}"
export LD_LIBRARY_PATH="${CONDA_PREFIX}/lib${LD_LIBRARY_PATH:+:"${LD_LIBRARY_PATH}"}"
export CMAKE_PREFIX_PATH="${CONDA_PREFIX}${CMAKE_PREFIX_PATH:+:"${CMAKE_PREFIX_PATH}"}"
if [[ -d "${CONDA_PREFIX}/lib/pkgconfig" ]]; then
    export PKG_CONFIG_PATH="${CONDA_PREFIX}/lib/pkgconfig${PKG_CONFIG_PATH:+:"${PKG_CONFIG_PATH}"}"
fi
if [[ -x "${CONDA_PREFIX}/bin/nvcc" || -f "${CONDA_PREFIX}/lib/libcudart.so" ]]; then
    export CUDA_HOME="${CONDA_PREFIX}"
fi
EOS
    fi

    if [[ ! -f "${CONDA_PREFIX}/etc/conda/deactivate.d/env-vars.sh" ]]; then
        # Create hook script on conda deactivate
        cat >"${CONDA_PREFIX}/etc/conda/deactivate.d/env-vars.sh" <<'EOS'
#!/usr/bin/env bash

export C_INCLUDE_PATH="${CONDA_C_INCLUDE_PATH_BACKUP}"
export CPLUS_INCLUDE_PATH="${CONDA_CPLUS_INCLUDE_PATH_BACKUP}"
export LIBRARY_PATH="${CONDA_LIBRARY_PATH_BACKUP}"
export LD_LIBRARY_PATH="${CONDA_LD_LIBRARY_PATH_BACKUP}"
export CMAKE_PREFIX_PATH="${CONDA_CMAKE_PREFIX_PATH_BACKUP}"
export PKG_CONFIG_PATH="${CONDA_PKG_CONFIG_PATH_BACKUP}"
export CUDA_HOME="${CONDA_CUDA_HOME_BACKUP}"

unset CONDA_C_INCLUDE_PATH_BACKUP
unset CONDA_CPLUS_INCLUDE_PATH_BACKUP
unset CONDA_LIBRARY_PATH_BACKUP
unset CONDA_LD_LIBRARY_PATH_BACKUP
unset CONDA_CMAKE_PREFIX_PATH_BACKUP
unset CONDA_PKG_CONFIG_PATH_BACKUP
unset CONDA_CUDA_HOME_BACKUP

[[ -z "${C_INCLUDE_PATH}" ]] && unset C_INCLUDE_PATH
[[ -z "${CPLUS_INCLUDE_PATH}" ]] && unset CPLUS_INCLUDE_PATH
[[ -z "${LIBRARY_PATH}" ]] && unset LIBRARY_PATH
[[ -z "${LD_LIBRARY_PATH}" ]] && unset LD_LIBRARY_PATH
[[ -z "${CMAKE_PREFIX_PATH}" ]] && unset CMAKE_PREFIX_PATH
[[ -z "${PKG_CONFIG_PATH}" ]] && unset PKG_CONFIG_PATH
[[ -z "${CUDA_HOME}" ]] && unset CUDA_HOME
EOS
    fi

    # Exit for non-Python environment
    [[ -x "${CONDA_PREFIX}/bin/python" ]] || continue

    # Create usercustomize.py in USER_SITE directory
    USER_SITE="$("${CONDA_PREFIX}/bin/python" -c 'from __future__ import print_function; import site; print(site.getusersitepackages())')"
    mkdir -p "${USER_SITE}"
    if [[ ! -s "${USER_SITE}/usercustomize.py" ]]; then
        touch "${USER_SITE}/usercustomize.py"
    fi
    if ! grep -qE '^\s*(import|from)\s+rich' "${USER_SITE}/usercustomize.py"; then
        [[ -s "${USER_SITE}/usercustomize.py" ]] && echo >>"${USER_SITE}/usercustomize.py"
        cat >>"${USER_SITE}/usercustomize.py" <<'EOS'
try:
    import rich.pretty
    import rich.traceback
except ImportError:
    pass
else:
    rich.pretty.install(indent_guides=True)
    rich.traceback.install(indent_guides=True, width=None, show_locals=True)
    del rich
EOS
    fi

done < <(conda info --envs | awk 'NF > 0 && $0 !~ /^#.*/ { printf("%s %s\n", $1, $NF) }')
EOF

    chmod 755 "${CONDA_BASE_PREFIX}/etc/init-envs.sh"

    # Setup IPython
    exec_cmd "\"${CONDA_DIR}/condabin/conda\" run --name=base ipython profile create"
    exec_cmd "sed -i -E 's/^\\s*#?\\s*(c.InteractiveShell.colors).*\$/\\1 = \"linux\"/g' \"\${HOME}/.ipython/profile_default/ipython_config.py\""
    exec_cmd "sed -i -E 's/^\\s*#?\\s*(c.InteractiveShell.colors).*\$/\\1 = \"linux\"/g' \"\${HOME}/.ipython/profile_default/ipython_kernel_config.py\""

    mkdir -p "${HOME}/.ipython/profile_default/startup"

    cat >"${HOME}/.ipython/profile_default/startup/00-rich.py" <<'EOF'
try:
    from rich import print
    import rich.pretty
    import rich.traceback
except ImportError:
    pass
else:
    rich.pretty.install(indent_guides=True)
    rich.traceback.install(indent_guides=True, width=None)
    del rich
EOF
elif [[ -d "${CONDA_BASE_PREFIX}" && -z "$(find -L "${CONDA_BASE_PREFIX}" -mindepth 1 -maxdepth 1)" ]]; then
    exec_cmd "rmdir \"${CONDA_DIR}\""
fi

# Install fonts
URL_LIST=("https://github.com/ryanoasis/nerd-fonts/releases/latest/download/DejaVuSansMono.zip")
if LATEST_CASCADIA_VERSION="$(get_latest_version "microsoft/cascadia-code")" &&
    [[ -n "${LATEST_CASCADIA_VERSION}" ]]; then
    URL_LIST+=("https://github.com/microsoft/cascadia-code/releases/latest/download/CascadiaCode-${LATEST_CASCADIA_VERSION#v}.zip")
fi
exec_cmd "wget -N -P \"${TMP_DIR}/fonts\" https://github.com/XuehaiPan/Dev-Setup/raw/HEAD/fonts/Menlo.ttc"
exec_cmd "wget -N -P \"${TMP_DIR}/fonts\" https://github.com/XuehaiPan/Dev-Setup/raw/HEAD/fonts/Microsoft-YaHei-Mono.ttf"
for url in "${URL_LIST[@]}"; do
    exec_cmd "wget -N -P \"${TMP_DIR}\" ${url}"
    exec_cmd "unzip -o \"${TMP_DIR}/$(basename "${url}")\" -d \"${TMP_DIR}/fonts\""
done

mkdir -p "${HOME}/.local/share/fonts"
exec_cmd "find -L \"${TMP_DIR}/fonts\" -not -empty -type f -name '*.[ot]t[fc]' \\
    -printf '==> cp -f \"%p\" \"\${HOME}/.local/share/fonts\"\n' \\
    -exec cp -f '{}' \"\${HOME}/.local/share/fonts\" ';'"
if [[ -n "${IN_WSL}" && -w "/mnt/c/Windows/Fonts" ]]; then
    exec_cmd "find -L \"${TMP_DIR}/fonts\" -not -empty -type f -name '*.ttf' \\
        -printf '==> cp -f \"%p\" \"/mnt/c/Windows/Fonts\"\n' \\
        -exec cp -f '{}' \"/mnt/c/Windows/Fonts\" ';'"
    REGKEY='HKLM\\\\SOFTWARE\\\\Microsoft\\\\Windows NT\\\\CurrentVersion\\\\Fonts'
    exec_cmd "find -L \"${TMP_DIR}/fonts\" -not -empty -type f -name '*.tt[fc]' -print0 | \\
        xargs -0 -I '{}' bash -c 'file=\"{}\"; font=\${file##*/}; \\
        command=\"/mnt/c/Windows/System32/reg.exe add \\\"${REGKEY}\\\" /v \\\"\${font%.tt[fc]} (TrueType)\\\" /t REG_SZ /d \\\"\${font}\\\" /f\"; \\
        echo \"\${command}\"; eval \"\${command}\"'"
fi
if [[ -x "$(command -v fc-cache)" ]]; then
    exec_cmd 'fc-cache --force'
fi

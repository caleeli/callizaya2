#!/usr/bin/env bash
set -euo pipefail

PROCESSMAKER_BRANCH=$1 || "feature/FOUR-34328"
PACKAGES_DIR="${PACKAGES_DIR:-/opt/packages}"
PM_DIR="${PM_DIR:-/opt/processmaker}"

# package-projects:feature/FOUR-34328
# mcp-studio:main
# package-testing:adjust_dependency

# Clona o actualiza un repositorio en /opt/packages/<pkg_name> en el branch indicado.
_sync_package_repo() {
  local pkg_name="$1"
  local branch="${2:-}"
  local repo_url="${3:-https://github.com/ProcessMaker/${pkg_name}.git}"
  local pkg_dir="${PACKAGES_DIR}/${pkg_name}"

  mkdir -p "$PACKAGES_DIR"

  if [ -d "${pkg_dir}/.git" ]; then
    echo ">>> Actualizando ${pkg_name} en ${pkg_dir}..."
    git -C "$pkg_dir" fetch --all --prune
    if [ -n "$branch" ]; then
      if git -C "$pkg_dir" show-ref --verify --quiet "refs/heads/${branch}"; then
        git -C "$pkg_dir" checkout "$branch"
      else
        git -C "$pkg_dir" checkout -b "$branch" "origin/${branch}"
      fi
      git -C "$pkg_dir" pull origin "$branch"
    else
      git -C "$pkg_dir" pull
    fi
  else
    echo ">>> Clonando ${pkg_name} en ${pkg_dir}..."
    rm -rf "$pkg_dir"
    if [ -n "$branch" ]; then
      git clone -b "$branch" "$repo_url" "$pkg_dir"
    else
      git clone "$repo_url" "$pkg_dir"
    fi
  fi
}

# Revisa si la variable existe en .env y la agrega o actualiza con el valor indicado.
# Uso: set_env_var <VAR> <value> [env_file]
set_env_var() {
  local var="${1:?Uso: set_env_var <VAR> <value> [env_file]}"
  local value="${2:?Uso: set_env_var <VAR> <value> [env_file]}"
  local env_file="${3:-${PM_DIR}/.env}"

  if [ ! -f "$env_file" ]; then
    echo "❌ No existe ${env_file}"
    return 1
  fi

  local escaped
  escaped=$(printf '%s' "$value" | sed -e 's/[\/&]/\\&/g')

  if grep -qE "^${var}=" "$env_file" 2>/dev/null; then
    sed -i "s|^${var}=.*|${var}=${escaped}|" "$env_file"
    echo "✅ ${var} actualizado a ${value}"
  else
    if [ -s "$env_file" ] && [ "$(tail -c1 "$env_file" | wc -l)" -eq 0 ]; then
      printf '\n' >> "$env_file"
    fi
    printf '%s=%s\n' "$var" "$value" >> "$env_file"
    echo "✅ ${var} agregado como ${value}"
  fi
}

# Linkea, actualiza o instala un paquete en /opt/processmaker desde /opt/packages.
# Uso: link_or_install_package <package_name> [branch] [repo_url]
link_or_install_package() {
  local raw_name="${1:?Uso: link_or_install_package <package_name> [branch] [repo_url]}"
  local branch="${2:-}"
  local pkg_name="${raw_name#processmaker/}"
  local repo_url="${3:-https://github.com/ProcessMaker/${pkg_name}.git}"
  local pkg_dir="${PACKAGES_DIR}/${pkg_name}"
  local vendor_dir="${PM_DIR}/vendor/processmaker/${pkg_name}"

  _sync_package_repo "$pkg_name" "$branch" "$repo_url"

  if [ -L "$vendor_dir" ]; then
    if [ "$(readlink "$vendor_dir")" != "$pkg_dir" ]; then
      echo ">>> Corrigiendo symlink ${vendor_dir} -> ${pkg_dir}"
      rm -f "$vendor_dir"
      ln -s "$pkg_dir" "$vendor_dir"
    else
      echo ">>> Symlink ${vendor_dir} ya apunta a ${pkg_dir} y quedó actualizado."
    fi
  elif [ -d "$vendor_dir" ]; then
    echo ">>> Paquete ${pkg_name} existe en vendor; reemplazando por symlink -> ${pkg_dir}"
    rm -rf "$vendor_dir"
    ln -s "$pkg_dir" "$vendor_dir"
  else
    echo ">>> Paquete ${pkg_name} no existe en vendor; instalando vía Composer path repository..."
    (
      cd "$PM_DIR"
      composer config "repositories.${pkg_name}" \
        "{\"type\":\"path\",\"url\":\"${pkg_dir}\",\"options\":{\"symlink\":true}}"
      composer require "processmaker/${pkg_name}:@dev" spomky-labs/otphp -W
    )
  fi
}

# ProcessMaker branch
cd "$PM_DIR"
#git checkout $PROCESSMAKER_BRANCH
#git pull

# Installation steps

link_or_install_package "package-projects" "feature/FOUR-34328"
link_or_install_package "mcp-studio" "main"

cd "$PM_DIR"
php artisan package-projects:install
php artisan mcp-studio:install

set_env_var "PM_STUDIO_MCP_ENABLED" "true" "${PM_DIR}/.env"
set_env_var "PM3_TO_PM4_MIGRATION_ENABLED" "true" "${PM_DIR}/.env"

php artisan config:clear
php artisan config:cache
APP_RUNNING_IN_CONSOLE=false php artisan route:clear
APP_RUNNING_IN_CONSOLE=false php artisan route:cache

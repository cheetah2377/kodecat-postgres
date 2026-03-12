#!/usr/bin/env bats

PROJECT_DIR="${BATS_TEST_DIRNAME}/.."

@test "docker-compose.prod.yml is valid YAML" {
  python3 -c "import yaml; yaml.safe_load(open('${PROJECT_DIR}/docker-compose.prod.yml'))"
}

@test "docker-compose.replica.yml is valid YAML" {
  if [ -f "${PROJECT_DIR}/docker-compose.replica.yml" ]; then
    python3 -c "import yaml; yaml.safe_load(open('${PROJECT_DIR}/docker-compose.replica.yml'))"
  fi
}

@test ".env.example exists and is non-empty" {
  [ -f "${PROJECT_DIR}/.env.example" ]
  [ -s "${PROJECT_DIR}/.env.example" ]
}

@test ".env.example documents all compose variables" {
  # Extract variable references from compose file
  VARS=$(grep -oE '\$\{[A-Za-z_][A-Za-z0-9_]*' "${PROJECT_DIR}/docker-compose.prod.yml" | sed 's/\${//' | sort -u)
  MISSING=0
  for var in $VARS; do
    if ! grep -q "^${var}=" "${PROJECT_DIR}/.env.example" && \
       ! grep -q "^#.*${var}" "${PROJECT_DIR}/.env.example"; then
      echo "Missing: $var"
      MISSING=$((MISSING+1))
    fi
  done
  [ "$MISSING" -eq 0 ]
}

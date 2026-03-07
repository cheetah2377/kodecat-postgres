#!/usr/bin/env bats

setup() {
  SCRIPTS_DIR="${BATS_TEST_DIRNAME}/../scripts"
  # Source library functions
  . "${SCRIPTS_DIR}/_lib.sh"
}

@test "sql_escape: doubles single quotes" {
  result=$(sql_escape "it's a test")
  [ "$result" = "it''s a test" ]
}

@test "sql_escape: no change for safe strings" {
  result=$(sql_escape "safe_string")
  [ "$result" = "safe_string" ]
}

@test "sql_escape: handles multiple quotes" {
  result=$(sql_escape "it's John's")
  [ "$result" = "it''s John''s" ]
}

@test "sql_escape: handles empty string" {
  result=$(sql_escape "")
  [ "$result" = "" ]
}

@test "sql_ident: doubles double quotes" {
  result=$(sql_ident 'my"table')
  [ "$result" = 'my""table' ]
}

@test "sql_ident: no change for safe identifiers" {
  result=$(sql_ident "my_table")
  [ "$result" = "my_table" ]
}

@test "is_int: valid positive integers" {
  is_int "42"
  is_int "0"
  is_int "1234567890"
}

@test "is_int: rejects empty string" {
  ! is_int ""
}

@test "is_int: rejects non-numeric" {
  ! is_int "abc"
  ! is_int "12.34"
  ! is_int "-5"
  ! is_int "12a"
}

@test "validate_name: accepts valid names" {
  validate_name "mydb"
  validate_name "my_db"
  validate_name "my-db"
  validate_name "my.db"
  validate_name "MyDB123"
}

@test "validate_name: rejects empty name" {
  run validate_name ""
  [ "$status" -ne 0 ]
}

@test "validate_name: rejects names with special characters" {
  run validate_name "my;db"
  [ "$status" -ne 0 ]
  run validate_name "my db"
  [ "$status" -ne 0 ]
  run validate_name "my'db"
  [ "$status" -ne 0 ]
}

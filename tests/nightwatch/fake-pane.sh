#!/bin/bash
cat "$1"; IFS= read -r line; printf '%s\n' "$line" > "$2"; sleep 300

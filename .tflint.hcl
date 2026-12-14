config {
  # Lint the module through the example's call too.
  call_module_type = "local"
}

plugin "terraform" {
  enabled = true
  preset  = "all"
}

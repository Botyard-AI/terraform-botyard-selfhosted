output "bot_slug" {
  description = "Slug of the self-hosted bot."
  value       = botyard_bot.this.slug
}

output "workload_identity" {
  description = "The identity registered on the bot."
  value       = module.runtime.workload_identity
}

output "egress_checklist" {
  description = "Destinations to allow through firewalls and the proxy."
  value       = module.runtime.egress_checklist
}

output "status_commands" {
  description = "kubectl commands to check the runtime."
  value       = module.runtime.status_commands
}

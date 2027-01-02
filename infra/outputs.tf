output "registry_id" {
  value = yandex_container_registry.dnd.id
}
output "static_bucket" {
  value = yandex_storage_bucket.static.bucket
}
output "alb_url" {
  value = var.deploy_workload ? "http://${yandex_vpc_address.alb[0].external_ipv4_address[0].address}" : null
}
output "vm_public_ip" {
  value = var.deploy_workload ? yandex_compute_instance.app[0].network_interface[0].nat_ip_address : null
}
output "serverless_id" {
  value = yandex_serverless_container.monster.id
}

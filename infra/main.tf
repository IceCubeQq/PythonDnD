locals {
  enabled    = var.deploy_workload ? 1 : 0
  app_path   = "cr.yandex/${yandex_container_registry.dnd.id}/dndinfo-app:${var.artifact_tag}"
  static_url = "https://storage.yandexcloud.net/${var.bucket_name}/static/"
}

resource "yandex_vpc_network" "dnd" {
  name = "${var.prefix}-network"
}
resource "yandex_vpc_subnet" "dnd" {
  name           = "${var.prefix}-subnet"
  zone           = var.zone
  network_id     = yandex_vpc_network.dnd.id
  v4_cidr_blocks = ["10.130.0.0/24"]
}
resource "yandex_vpc_security_group" "alb" {
  name       = "${var.prefix}-alb-sg"
  network_id = yandex_vpc_network.dnd.id
  ingress {
    protocol       = "TCP"
    port           = 80
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    protocol          = "TCP"
    port              = 30080
    predefined_target = "loadbalancer_healthchecks"
  }
  egress {
    protocol       = "TCP"
    port           = 8080
    v4_cidr_blocks = ["10.130.0.0/24"]
  }
}
resource "yandex_vpc_security_group" "app" {
  name       = "${var.prefix}-app-sg"
  network_id = yandex_vpc_network.dnd.id
  ingress {
    protocol       = "TCP"
    port           = 22
    v4_cidr_blocks = [var.admin_cidr]
  }
  ingress {
    protocol          = "TCP"
    port              = 8080
    security_group_id = yandex_vpc_security_group.alb.id
  }
  ingress {
    protocol          = "TCP"
    port              = 8080
    predefined_target = "loadbalancer_healthchecks"
  }
  egress {
    protocol       = "ANY"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}
resource "yandex_container_registry" "dnd" {
  name = "${var.prefix}-registry"
}
resource "yandex_storage_bucket" "static" {
  bucket   = var.bucket_name
  max_size = 1073741824
  anonymous_access_flags {
    read        = true
    list        = false
    config_read = false
  }
}
resource "yandex_iam_service_account" "app" {
  name = "${var.prefix}-app"
}

resource "yandex_container_registry_iam_binding" "pull" {
  registry_id = yandex_container_registry.dnd.id
  role        = "container-registry.images.puller"
  members     = ["serviceAccount:${yandex_iam_service_account.app.id}"]
}

resource "yandex_vpc_address" "alb" {
  count = local.enabled
  name  = "${var.prefix}-public"
  external_ipv4_address {
    zone_id = var.zone
  }
}
resource "yandex_compute_instance" "app" {
  count              = local.enabled
  name               = "${var.prefix}-vm"
  zone               = var.zone
  platform_id        = "standard-v3"
  service_account_id = yandex_iam_service_account.app.id
  resources {
    cores  = 2
    memory = 2
  }
  boot_disk {
    initialize_params {
      image_id = var.image_id
      type     = "network-ssd"
      size     = 20
    }
  }
  network_interface {
    subnet_id          = yandex_vpc_subnet.dnd.id
    nat                = true
    security_group_ids = [yandex_vpc_security_group.app.id]
  }
  metadata = {
    ssh-keys = "user:${var.ssh_public_key}"
    user-data = "#cloud-config\n${yamlencode({
      package_update = true
      packages       = ["docker.io", "curl", "openssl"]
      write_files = [
        { path = "/usr/local/sbin/dnd-launch", permissions = "0750", content = templatefile("${path.module}/scripts/launch.sh.tftpl", {
          app_image  = local.app_path
          static_url = local.static_url
          alb_ip     = yandex_vpc_address.alb[0].external_ipv4_address[0].address
        }) },
        { path = "/etc/systemd/system/dnd.service", permissions = "0644", content = file("${path.module}/scripts/dnd.service") }
      ]
      runcmd = [["systemctl", "daemon-reload"], ["systemctl", "enable", "--now", "dnd.service"]]
    })}"
  }
  depends_on = [
    yandex_container_registry_iam_binding.pull,
  ]
}
resource "yandex_alb_target_group" "dnd" {
  count = local.enabled
  name  = "${var.prefix}-targets"
  target {
    subnet_id  = yandex_vpc_subnet.dnd.id
    ip_address = yandex_compute_instance.app[0].network_interface[0].ip_address
  }
}
resource "yandex_alb_backend_group" "dnd" {
  count = local.enabled
  name  = "${var.prefix}-backend"
  http_backend {
    name             = "django"
    weight           = 1
    port             = 8080
    target_group_ids = [yandex_alb_target_group.dnd[0].id]
    healthcheck {
      timeout  = "3s"
      interval = "5s"
      http_healthcheck {
        path = "/"
        host = "localhost"
      }
    }
  }
}
resource "yandex_alb_http_router" "dnd" {
  count = local.enabled
  name  = "${var.prefix}-router"
}
resource "yandex_alb_virtual_host" "dnd" {
  count          = local.enabled
  name           = "${var.prefix}-host"
  http_router_id = yandex_alb_http_router.dnd[0].id
  route {
    name = "app"
    http_route {
      http_match {
        path {
          prefix = "/"
        }
      }
      http_route_action {
        backend_group_id = yandex_alb_backend_group.dnd[0].id
        timeout          = "30s"
      }
    }
  }
}
resource "yandex_alb_load_balancer" "dnd" {
  count              = local.enabled
  name               = "${var.prefix}-alb"
  network_id         = yandex_vpc_network.dnd.id
  security_group_ids = [yandex_vpc_security_group.alb.id]
  allocation_policy {
    location {
      zone_id   = var.zone
      subnet_id = yandex_vpc_subnet.dnd.id
    }
  }
  listener {
    name = "http"
    endpoint {
      address {
        external_ipv4_address {
          address = yandex_vpc_address.alb[0].external_ipv4_address[0].address
        }
      }
      ports = [80]
    }
    http {
      handler {
        http_router_id = yandex_alb_http_router.dnd[0].id
      }
    }
  }
  depends_on = [yandex_alb_virtual_host.dnd]
}

resource "yandex_serverless_container" "monster" {
  name               = "dnd-monster-serverless"
  memory             = 512
  cores              = 1
  execution_timeout  = "10s"
  concurrency        = 1
  service_account_id = "ajemtik8h552rg1p7j0b"

  image {
    url = "cr.yandex/crpmgbbf5d7a3jjkucsp/dnd-serverless:latest"
  }
}

resource "yandex_serverless_container_iam_binding" "monster_invoke" {
  container_id = yandex_serverless_container.monster.id
  role         = "serverless-containers.containerInvoker"
  members      = ["serviceAccount:ajemtik8h552rg1p7j0b"]
}

resource "yandex_monitoring_dashboard" "dnd_alb" {
  name        = "dnd-alb-monitoring"
  description = "ALB monitoring for DnD project"
  title       = "DnD ALB Monitoring"

  widgets {
    chart {
      title      = "RPS"
      chart_id   = "rps"
      queries {
        target {
          query = "{project=\"folder__b1g9qjlufpous1fht1cr\", cluster=\"default\", service=\"__application-load-balancer__\", name=\"load_balancer.requests_count_per_second\", load_balancer=\"ds7pk4rsq09sdish3du3\"}"
        }
      }
    }
    position {
      h = 10
      w = 20
      x = 0
      y = 0
    }
  }

  widgets {
    chart {
      title      = "Latency"
      chart_id   = "latency"
      queries {
        target {
          query = "{project=\"folder__b1g9qjlufpous1fht1cr\", cluster=\"default\", service=\"__application-load-balancer__\", name=\"load_balancer.requests_latency_milliseconds\", load_balancer=\"ds7pk4rsq09sdish3du3\"}"
        }
      }
    }
    position {
      h = 10
      w = 20
      x = 0
      y = 10
    }
  }

  widgets {
    chart {
      title      = "5XX"
      chart_id   = "5xx"
      queries {
        target {
          query = "{project=\"folder__b1g9qjlufpous1fht1cr\", cluster=\"default\", service=\"__application-load-balancer__\", name=\"load_balancer.requests_count_per_second\", load_balancer=\"ds7pk4rsq09sdish3du3\", code=\"5*\"}"
        }
      }
    }
    position {
      h = 10
      w = 20
      x = 0
      y = 20
    }
  }
}
# Third-party notices

## Kubernetes dashboards

The JSON files under `dashboards/` are derived from the
[`dotdc/grafana-dashboards-kubernetes`](https://github.com/dotdc/grafana-dashboards-kubernetes)
project, which is licensed under the Apache License, Version 2.0.

Upstream dashboards and Grafana.com IDs:

| Module file | Upstream dashboard | Grafana.com ID |
|---|---|---|
| `dashboards/kubernetes-views-global.json` | Kubernetes / Views / Global | 15757 |
| `dashboards/kubernetes-views-namespaces.json` | Kubernetes / Views / Namespaces | 15758 |
| `dashboards/kubernetes-views-nodes.json` | Kubernetes / Views / Nodes | 15759 |
| `dashboards/kubernetes-views-pods.json` | Kubernetes / Views / Pods | 15760 |
| `dashboards/kubernetes-system-api-server.json` | Kubernetes / System / API Server | 15761 |
| `dashboards/kubernetes-system-coredns.json` | Kubernetes / System / CoreDNS | 15762 |

The files are adapted for this module: their filenames and Grafana datasource
defaults were adjusted, and some dashboard variable defaults and label matchers
were changed to work with this module's scraped label set. The dashboard JSON
retains the upstream `gnetId`, description and source metadata.

The upstream project's Apache-2.0 license text is included at
[`LICENSES/Apache-2.0.txt`](LICENSES/Apache-2.0.txt). The rest of this
repository is licensed under the MIT License; see [`LICENSE`](LICENSE).

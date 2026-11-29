# Kubernetes and cloud tooling
{ pkgs, ... }:

{
  home.packages = with pkgs; [
    kubectl
    kubectx # Includes kubens and shell completions.
    (pkgs.writeShellScriptBin "kubectl-ctx" ''
      exec ${pkgs.kubectx}/bin/kubectx "$@"
    '')
    (pkgs.writeShellScriptBin "kubectl-ns" ''
      exec ${pkgs.kubectx}/bin/kubens "$@"
    '')
    k3d
    k9s
    kubespy
    kdash
    (google-cloud-sdk.withExtraComponents ([ google-cloud-sdk.components.gke-gcloud-auth-plugin ]))
    infra
  ];
}

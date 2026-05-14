defmodule Swoosh.Adapters.ExAwsAmazonSESv2 do
  @moduledoc ~S"""
  An adapter that wraps `Swoosh.Adapters.AmazonSESv2` to use credentials from `ExAws`.

  You may prefer this adapter to `Swoosh.Adapters.AmazonSESv2` if you have
  already configured ExAws for your project and are using instance role
  credentials.
  """

  use Swoosh.Adapter,
    required_deps: [gen_smtp: :mimemail, ex_aws: ExAws.Config],
    required_config: []

  alias Swoosh.Email
  alias Swoosh.Adapters.AmazonSESv2

  def deliver(%Email{} = email, config \\ []) do
    region_override = Keyword.get(config, :region)
    credentials = get_credentials(region_override)
    config = add_credentials(config, credentials)

    email
    |> add_security_token(credentials)
    |> AmazonSESv2.deliver(config)
  end

  defp get_credentials(nil), do: ExAws.Config.new(:ses)
  defp get_credentials(region), do: ExAws.Config.new(:ses, region: region)

  defp add_credentials(config, credentials) do
    Keyword.merge(
      [
        access_key: credentials.access_key_id,
        secret: credentials.secret_access_key,
        region: credentials.region
      ],
      config
    )
  end

  defp add_security_token(email, %{security_token: token}) do
    Email.put_provider_option(email, :security_token, token)
  end

  defp add_security_token(email, _), do: email
end

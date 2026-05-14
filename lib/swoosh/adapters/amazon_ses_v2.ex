defmodule Swoosh.Adapters.AmazonSESv2 do
  @moduledoc ~S"""
  An adapter that sends email using Amazon SES API v2.

  This adapter uses the SES v2 `SendEmail` action with `Raw` content. Swoosh
  still builds the MIME message with `:gen_smtp`, so attachments, BCC handling,
  display-name escaping, and other MIME behavior match `Swoosh.Adapters.AmazonSES`.

  ## Configuration options

  ### Required

    * `:region` - the AWS region
    * `:access_key` - the IAM access key
    * `:secret` - the IAM secret

  ### Optional

    * `:host` - endpoint override, primarily for tests
    * `:ses_from_email_address` - mapped to `FromEmailAddress`
    * `:ses_from_email_address_identity_arn` - mapped to `FromEmailAddressIdentityArn`
    * `:ses_feedback_forwarding_email_address` - mapped to `FeedbackForwardingEmailAddress`
    * `:ses_feedback_forwarding_email_address_identity_arn` - mapped to `FeedbackForwardingEmailAddressIdentityArn`

  ## Provider Options

    * `:tags` - list of `%{name: name, value: value}` maps, sent as `EmailTags`
    * `:configuration_set_name` - sent as `ConfigurationSetName`
    * `:security_token` - sent as the `X-Amz-Security-Token` header
    * `:list_management_options` - `%{contact_list_name: name, topic_name: topic}`,
      sent as `ListManagementOptions`. `:topic_name` is optional.

  ## Example

      import Swoosh.Email

      new()
      |> from("guybrush.threepwood@pirates.grog")
      |> to("elaine.marley@triisland.gov")
      |> subject("Mighty Pirate Newsletter")
      |> text_body("Hello")
      |> put_provider_option(:list_management_options, %{
        contact_list_name: "pirates",
        topic_name: "weekly-news"
      })
  """

  use Swoosh.Adapter,
    required_config: [:region, :access_key, :secret],
    required_deps: [gen_smtp: :mimemail]

  alias Swoosh.Email
  alias Swoosh.Adapters.AmazonSES.Sigv4
  alias Swoosh.Adapters.SMTP.Helpers, as: SMTPHelper

  @base_headers %{"Content-Type" => "application/json"}
  @host_prefix "email."
  @host_suffix ".amazonaws.com"
  @path "/v2/email/outbound-emails"

  def deliver(%Email{} = email, config \\ []) do
    body = email |> prepare_body(config) |> Swoosh.json_library().encode!()
    url = base_url(config)
    headers = prepare_headers(@base_headers, body, config, email.provider_options)

    case Swoosh.ApiClient.post(url, headers, body, email) do
      {:ok, 200, headers, body} ->
        {:ok, parse_response(body, headers)}

      {:ok, code, _headers, body} when code > 399 ->
        {:error, parse_error_response(body)}

      {_, reason} ->
        {:error, reason}
    end
  end

  defp prepare_body(email, config) do
    %{
      "Content" => %{
        "Raw" => %{
          "Data" => generate_raw_message_data(email, config)
        }
      }
    }
    |> prepare_configuration_set_name(email)
    |> prepare_tags(email)
    |> prepare_list_management_options(email)
    |> prepare_config_param(config, :ses_from_email_address, "FromEmailAddress")
    |> prepare_config_param(
      config,
      :ses_from_email_address_identity_arn,
      "FromEmailAddressIdentityArn"
    )
    |> prepare_config_param(
      config,
      :ses_feedback_forwarding_email_address,
      "FeedbackForwardingEmailAddress"
    )
    |> prepare_config_param(
      config,
      :ses_feedback_forwarding_email_address_identity_arn,
      "FeedbackForwardingEmailAddressIdentityArn"
    )
  end

  defp prepare_configuration_set_name(body, %{provider_options: %{configuration_set_name: name}}) do
    Map.put(body, "ConfigurationSetName", name)
  end

  defp prepare_configuration_set_name(body, _email), do: body

  defp prepare_tags(body, %{provider_options: %{tags: tags}}) do
    Map.put(
      body,
      "EmailTags",
      Enum.map(tags, fn %{name: name, value: value} -> %{"Name" => name, "Value" => value} end)
    )
  end

  defp prepare_tags(body, _email), do: body

  defp prepare_list_management_options(body, %{
         provider_options: %{
           list_management_options: %{contact_list_name: contact_list_name} = opts
         }
       }) do
    list_management_options = %{"ContactListName" => contact_list_name}

    list_management_options =
      case Map.fetch(opts, :topic_name) do
        {:ok, nil} -> list_management_options
        {:ok, topic_name} -> Map.put(list_management_options, "TopicName", topic_name)
        :error -> list_management_options
      end

    Map.put(body, "ListManagementOptions", list_management_options)
  end

  defp prepare_list_management_options(body, _email), do: body

  defp prepare_config_param(body, config, key, field) do
    case Keyword.fetch(config, key) do
      {:ok, value} -> Map.put(body, field, value)
      :error -> body
    end
  end

  defp generate_raw_message_data(email, config) do
    email
    |> SMTPHelper.body([{:keep_bcc, true} | config])
    |> Base.encode64()
  end

  defp prepare_headers(headers, body, config, provider_options) do
    sigv4_config = Keyword.put(config, :host, host(config))

    headers
    |> Sigv4.sign(body, sigv4_config, path: @path)
    |> prepare_header_security_token(provider_options)
    |> Map.to_list()
  end

  defp prepare_header_security_token(headers, %{security_token: token}) do
    Map.put(headers, "X-Amz-Security-Token", token)
  end

  defp prepare_header_security_token(headers, _provider_options), do: headers

  defp base_url(config) do
    case config[:host] do
      nil -> "https://" <> host(config) <> @path
      host -> host <> @path
    end
  end

  defp host(config), do: @host_prefix <> config[:region] <> @host_suffix

  defp parse_response(body, headers) do
    %{"MessageId" => message_id} = Swoosh.json_library().decode!(body)

    %{id: message_id, request_id: request_id(headers)}
  end

  defp parse_error_response(body) do
    case Swoosh.json_library().decode(body) do
      {:ok, body} ->
        %{
          code: Map.get(body, "__type") || Map.get(body, "Type") || Map.get(body, "Code"),
          message: Map.get(body, "message") || Map.get(body, "Message")
        }

      {:error, _} ->
        body
    end
  end

  defp request_id(headers) do
    headers
    |> Enum.find_value(fn {key, value} ->
      if String.downcase(key) in ["x-amzn-requestid", "x-amzn-request-id"] do
        value
      end
    end)
  end
end

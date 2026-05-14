defmodule Swoosh.Adapters.AmazonSESv2Test do
  use Swoosh.AdapterCase, async: true

  import Plug.Conn
  import Swoosh.Email
  alias Swoosh.Adapters.AmazonSESv2

  @success_response ~s({"MessageId":"messageId"})
  @error_response ~s({"__type":"BadRequestException","message":"Error Message"})

  setup_all do
    config = [
      region: "us-east-1",
      access_key: "test_access",
      secret: "test_secret"
    ]

    valid_email =
      new()
      |> from("guybrush.threepwood@pirates.grog")
      |> to("elaine.marley@triisland.gov")
      |> subject("Mighty Pirate Newsletter")
      |> text_body("Hello")
      |> html_body("<h1>Hello</h1>")

    {:ok, valid_email: valid_email, config: config}
  end

  setup context do
    bypass = Bypass.open()
    config = Keyword.put(context[:config], :host, "http://localhost:#{bypass.port}")

    %{bypass: bypass, config: config}
  end

  test "a sent email posts raw JSON content and returns message/request ids", %{
    bypass: bypass,
    config: config,
    valid_email: email
  } do
    Bypass.expect(bypass, fn conn ->
      conn = parse(conn)

      assert conn.request_path == "/v2/email/outbound-emails"
      assert conn.method == "POST"
      assert get_req_header(conn, "content-type") == ["application/json"]
      assert [authorization_header] = get_req_header(conn, "authorization")
      assert authorization_header =~ "AWS4-HMAC-SHA256 Credential=test_access/"

      assert {:ok, raw_message} =
               conn.body_params["Content"]["Raw"]["Data"] |> Base.decode64()

      assert raw_message =~ "Subject: Mighty Pirate Newsletter"
      refute Map.has_key?(conn.body_params, "Destination")

      conn
      |> put_resp_header("x-amzn-RequestId", "requestId")
      |> resp(200, @success_response)
    end)

    assert AmazonSESv2.deliver(email, config) ==
             {:ok, %{id: "messageId", request_id: "requestId"}}
  end

  test "request_id is nil when the response header is absent", %{
    bypass: bypass,
    config: config,
    valid_email: email
  } do
    Bypass.expect(bypass, fn conn ->
      conn = parse(conn)
      assert conn.request_path == "/v2/email/outbound-emails"
      resp(conn, 200, @success_response)
    end)

    assert AmazonSESv2.deliver(email, config) ==
             {:ok, %{id: "messageId", request_id: nil}}
  end

  test "provider options serialize to SES v2 fields", %{bypass: bypass, config: config} do
    email =
      new()
      |> from("guybrush.threepwood@pirates.grog")
      |> to("elaine.marley@triisland.gov")
      |> subject("Mighty Pirate Newsletter")
      |> text_body("Hello")
      |> put_provider_option(:tags, [%{name: "name1", value: "test1"}])
      |> put_provider_option(:configuration_set_name, "configuration_set_name1")
      |> put_provider_option(:security_token, "session-token")
      |> put_provider_option(:list_management_options, %{
        contact_list_name: "pirates",
        topic_name: "weekly"
      })

    Bypass.expect(bypass, fn conn ->
      conn = parse(conn)

      assert get_req_header(conn, "x-amz-security-token") == ["session-token"]

      assert %{
               "ConfigurationSetName" => "configuration_set_name1",
               "EmailTags" => [%{"Name" => "name1", "Value" => "test1"}],
               "ListManagementOptions" => %{
                 "ContactListName" => "pirates",
                 "TopicName" => "weekly"
               }
             } = conn.body_params

      resp(conn, 200, @success_response)
    end)

    assert AmazonSESv2.deliver(email, config) ==
             {:ok, %{id: "messageId", request_id: nil}}
  end

  test "list management options omit topic name when absent", %{bypass: bypass, config: config} do
    email =
      new()
      |> from("guybrush.threepwood@pirates.grog")
      |> to("elaine.marley@triisland.gov")
      |> text_body("Hello")
      |> put_provider_option(:list_management_options, %{contact_list_name: "pirates"})

    Bypass.expect(bypass, fn conn ->
      conn = parse(conn)

      assert conn.body_params["ListManagementOptions"] == %{"ContactListName" => "pirates"}

      resp(conn, 200, @success_response)
    end)

    assert AmazonSESv2.deliver(email, config) ==
             {:ok, %{id: "messageId", request_id: nil}}
  end

  test "optional config params are present in the API request body when set", %{
    bypass: bypass,
    config: config,
    valid_email: email
  } do
    config =
      config ++
        [
          ses_from_email_address: "aaa@bbb.com",
          ses_from_email_address_identity_arn:
            "arn:aws:ses:us-east-1:123:identity/from.example.com",
          ses_feedback_forwarding_email_address: "feedback@example.com",
          ses_feedback_forwarding_email_address_identity_arn:
            "arn:aws:ses:us-east-1:123:identity/feedback.example.com"
        ]

    Bypass.expect(bypass, fn conn ->
      conn = parse(conn)

      assert %{
               "FromEmailAddress" => "aaa@bbb.com",
               "FromEmailAddressIdentityArn" =>
                 "arn:aws:ses:us-east-1:123:identity/from.example.com",
               "FeedbackForwardingEmailAddress" => "feedback@example.com",
               "FeedbackForwardingEmailAddressIdentityArn" =>
                 "arn:aws:ses:us-east-1:123:identity/feedback.example.com"
             } = conn.body_params

      resp(conn, 200, @success_response)
    end)

    assert AmazonSESv2.deliver(email, config) ==
             {:ok, %{id: "messageId", request_id: nil}}
  end

  test "optional config params are absent when not set", %{
    bypass: bypass,
    config: config,
    valid_email: email
  } do
    Bypass.expect(bypass, fn conn ->
      conn = parse(conn)

      refute Map.has_key?(conn.body_params, "FromEmailAddress")
      refute Map.has_key?(conn.body_params, "FromEmailAddressIdentityArn")
      refute Map.has_key?(conn.body_params, "FeedbackForwardingEmailAddress")
      refute Map.has_key?(conn.body_params, "FeedbackForwardingEmailAddressIdentityArn")

      resp(conn, 200, @success_response)
    end)

    assert AmazonSESv2.deliver(email, config) ==
             {:ok, %{id: "messageId", request_id: nil}}
  end

  test "deliver/1 encodes bcc in the raw MIME body", %{bypass: bypass, config: config} do
    email =
      new()
      |> from({"G Threepwood", "guybrush.threepwood@pirates.grog"})
      |> bcc("stan@coolshirt.com")
      |> text_body("Hello")

    Bypass.expect(bypass, fn conn ->
      conn = parse(conn)

      assert {:ok, raw_message} =
               conn.body_params["Content"]["Raw"]["Data"] |> Base.decode64()

      assert String.contains?(raw_message, "Bcc: stan@coolshirt.com\r\n")

      resp(conn, 200, @success_response)
    end)

    assert AmazonSESv2.deliver(email, config) ==
             {:ok, %{id: "messageId", request_id: nil}}
  end

  test "deliver/1 preserves MIME escaping for quotes and backslashes", %{
    bypass: bypass,
    config: config
  } do
    email =
      new()
      |> from({~s|G Threepwood, "Mighty Pirate"|, "guybrush.threepwood@pirates.grog"})
      |> to({~s|Elaine Marley\\|, "elaine.marley@triisland.gov"})
      |> text_body("Hello")

    Bypass.expect(bypass, fn conn ->
      conn = parse(conn)

      assert {:ok, raw_message} =
               conn.body_params["Content"]["Raw"]["Data"] |> Base.decode64()

      assert String.contains?(
               raw_message,
               ~s|From: "G Threepwood, \\"Mighty Pirate\\"" <guybrush.threepwood@pirates.grog>\r\n|
             )

      assert String.contains?(
               raw_message,
               ~s|To: "Elaine Marley\\\\" <elaine.marley@triisland.gov>\r\n|
             )

      resp(conn, 200, @success_response)
    end)

    assert AmazonSESv2.deliver(email, config) ==
             {:ok, %{id: "messageId", request_id: nil}}
  end

  test "a sent email that returns an api error parses correctly", %{
    bypass: bypass,
    config: config,
    valid_email: email
  } do
    Bypass.expect(bypass, fn conn ->
      conn = parse(conn)
      assert conn.request_path == "/v2/email/outbound-emails"
      resp(conn, 400, @error_response)
    end)

    assert AmazonSESv2.deliver(email, config) ==
             {:error, %{code: "BadRequestException", message: "Error Message"}}
  end

  test "validate_config/1 with valid config", %{config: config} do
    assert AmazonSESv2.validate_config(config) == :ok
  end

  test "validate_config/1 with invalid config" do
    assert_raise ArgumentError,
                 """
                 expected [:secret, :access_key, :region] to be set, got: []
                 """,
                 fn ->
                   AmazonSESv2.validate_config([])
                 end
  end
end

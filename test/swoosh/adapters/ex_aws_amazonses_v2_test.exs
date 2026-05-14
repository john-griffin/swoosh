defmodule Swoosh.Adapters.ExAwsAmazonSESv2Test do
  use Swoosh.AdapterCase, async: true

  import Plug.Conn
  import Swoosh.Email
  alias Swoosh.Adapters.ExAwsAmazonSESv2

  @success_response ~s({"MessageId":"messageId"})

  setup_all do
    valid_email =
      new()
      |> from("guybrush.threepwood@pirates.grog")
      |> to("elaine.marley@triisland.gov")
      |> subject("Mighty Pirate Newsletter")
      |> text_body("Hello")
      |> html_body("<h1>Hello</h1>")

    Application.ensure_all_started(:ex_aws)

    {:ok, valid_email: valid_email}
  end

  setup do
    bypass = Bypass.open()
    config = [host: "http://localhost:#{bypass.port}"]

    Application.put_env(:ex_aws, :access_key_id, "FAKE")
    Application.put_env(:ex_aws, :secret_access_key, "FAKE")
    Application.put_env(:ex_aws, :region, "us-east-1")
    Application.put_env(:ex_aws, :security_token, "TOKEN")

    on_exit(fn ->
      Application.put_env(:ex_aws, :access_key_id, nil)
      Application.put_env(:ex_aws, :secret_access_key, nil)
      Application.put_env(:ex_aws, :region, nil)
      Application.put_env(:ex_aws, :security_token, nil)
    end)

    %{bypass: bypass, config: config}
  end

  test "a sent email uses credentials and security token from ExAws", %{
    bypass: bypass,
    config: config,
    valid_email: email
  } do
    Bypass.expect(bypass, fn conn ->
      conn = parse(conn)

      [authorization_header] = get_req_header(conn, "authorization")
      assert "AWS4-HMAC-SHA256 Credential=FAKE/" <> _ = authorization_header
      assert authorization_header =~ "us-east-1"
      assert get_req_header(conn, "x-amz-security-token") == ["TOKEN"]

      resp(conn, 200, @success_response)
    end)

    assert ExAwsAmazonSESv2.deliver(email, config) ==
             {:ok, %{id: "messageId", request_id: nil}}
  end

  test "unsupported region can be overridden with a supported region", %{
    bypass: bypass,
    config: config,
    valid_email: email
  } do
    Application.put_env(:ex_aws, :region, "ap-east-1")

    Bypass.expect(bypass, fn conn ->
      conn = parse(conn)

      [authorization_header] = get_req_header(conn, "authorization")
      assert "AWS4-HMAC-SHA256 Credential=FAKE/" <> _ = authorization_header
      assert authorization_header =~ "us-east-1"

      resp(conn, 200, @success_response)
    end)

    config = Keyword.put(config, :region, "us-east-1")

    assert ExAwsAmazonSESv2.deliver(email, config) ==
             {:ok, %{id: "messageId", request_id: nil}}
  end

  test "validate_config/1 with valid config", %{config: config} do
    assert ExAwsAmazonSESv2.validate_config(config) == :ok
  end
end

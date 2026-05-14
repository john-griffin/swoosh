defmodule Swoosh.Adapters.AmazonSES.Sigv4Test do
  use ExUnit.Case, async: true

  alias Swoosh.Adapters.AmazonSES.Sigv4

  @date_time ~U[2026-05-14 12:34:56Z]

  test "formats AWS dates" do
    assert Sigv4.amz_date(@date_time) == "20260514"
    assert Sigv4.amz_datetime(@date_time) == "20260514T123456Z"
  end

  test "canonical request lowercases and sorts signed headers" do
    canonical_request =
      Sigv4.canonical_request("{}", "/v2/email/outbound-emails", %{
        "X-Amz-Date" => "20260514T123456Z",
        "Content-Type" => "application/json",
        "Host" => "email.us-east-1.amazonaws.com"
      })

    assert canonical_request =~
             "content-type:application/json\nhost:email.us-east-1.amazonaws.com\nx-amz-date:20260514T123456Z"

    assert canonical_request =~ "\ncontent-type;host;x-amz-date\n"
  end

  test "sign/4 adds authorization header using the configured credential scope" do
    headers =
      Sigv4.sign(
        %{"Content-Type" => "application/json"},
        "{}",
        [
          host: "email.us-east-1.amazonaws.com",
          region: "us-east-1",
          access_key: "test_access",
          secret: "test_secret"
        ],
        path: "/v2/email/outbound-emails",
        date_time: @date_time
      )

    assert headers["X-Amz-Date"] == "20260514T123456Z"
    assert headers["Content-Length"] == "2"

    assert headers["Authorization"] =~
             "AWS4-HMAC-SHA256 Credential=test_access/20260514/us-east-1/ses/aws4_request"

    assert headers["Authorization"] =~ "SignedHeaders=content-length;content-type;host;x-amz-date"
  end
end

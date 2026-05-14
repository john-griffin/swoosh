defmodule Swoosh.Adapters.AmazonSES.Sigv4 do
  @moduledoc false

  @encoding "AWS4-HMAC-SHA256"
  @default_service_name "ses"

  def sign(headers, body, config, opts \\ []) do
    date_time = Keyword.get(opts, :date_time, DateTime.utc_now())
    path = Keyword.get(opts, :path, "/")
    service_name = Keyword.get(opts, :service_name, @default_service_name)

    headers =
      headers
      |> put_header("Host", config[:host])
      |> put_header("X-Amz-Date", amz_datetime(date_time))
      |> put_header("Content-Length", body |> String.length() |> to_string())

    signed_header_list = generate_signed_header_list(headers)
    headers_string = setup_headers_string(headers)

    signature =
      body
      |> determine_request_hash(path, headers_string, signed_header_list)
      |> generate_signing_string(config, date_time, service_name)
      |> generate_signature(date_time, config[:region], config[:secret], service_name)

    put_header(
      headers,
      "Authorization",
      prepare_authorization(config, signed_header_list, date_time, signature, service_name)
    )
  end

  def amz_date(dt) do
    date_string =
      Enum.map_join(
        [dt.month, dt.day],
        &String.pad_leading(to_string(&1), 2, "0")
      )

    "#{dt.year}#{date_string}"
  end

  def amz_datetime(dt) do
    time_string =
      Enum.map_join(
        [dt.hour, dt.minute, dt.second],
        &String.pad_leading(to_string(&1), 2, "0")
      )

    "#{amz_date(dt)}T#{time_string}Z"
  end

  def canonical_request(body, path, headers) do
    signed_header_list = generate_signed_header_list(headers)
    headers_string = setup_headers_string(headers)
    hashed_body = :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)

    [
      "POST",
      path,
      "",
      headers_string,
      "",
      signed_header_list,
      hashed_body
    ]
    |> Enum.join("\n")
  end

  defp put_header(headers, _key, nil), do: headers
  defp put_header(headers, key, value), do: Map.put(headers, key, value)

  defp setup_headers_string(headers) do
    headers
    |> Enum.sort_by(fn {k, _v} -> String.downcase(k) end)
    |> Enum.map_join("\n", fn {k, v} -> "#{String.downcase(k)}:#{v}" end)
  end

  defp generate_signed_header_list(headers) do
    headers
    |> Map.keys()
    |> Enum.map(&String.downcase/1)
    |> Enum.sort()
    |> Enum.join(";")
  end

  defp determine_request_hash(body, path, headers, signed_header_list) do
    body
    |> canonical_request(path, headers, signed_header_list)
    |> then(&:crypto.hash(:sha256, &1))
    |> Base.encode16(case: :lower)
  end

  defp canonical_request(body, path, headers, signed_header_list) do
    hashed_body = :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)

    [
      "POST",
      path,
      "",
      "#{headers}",
      "",
      signed_header_list,
      hashed_body
    ]
    |> Enum.join("\n")
  end

  defp generate_signing_string(request_hash, config, dt, service_name) do
    date = amz_date(dt)
    normalized_date_time = amz_datetime(dt)

    [
      @encoding,
      "#{normalized_date_time}",
      "#{date}/#{config[:region]}/#{service_name}/aws4_request",
      request_hash
    ]
    |> Enum.join("\n")
  end

  defp generate_signature(string_to_sign, date_time, region, secret, service_name) do
    ("AWS4" <> secret)
    |> encrypt_value(amz_date(date_time))
    |> encrypt_value(region)
    |> encrypt_value(service_name)
    |> encrypt_value("aws4_request")
    |> encrypt_value(string_to_sign)
    |> Base.encode16(case: :lower)
  end

  defp prepare_authorization(config, signed_header_list, date_time, signature, service_name) do
    date = amz_date(date_time)

    credential = "#{config[:access_key]}/#{date}/#{config[:region]}/#{service_name}/aws4_request"

    "#{@encoding} Credential=#{credential}, SignedHeaders=#{signed_header_list}, Signature=#{signature}"
  end

  defp encrypt_value(secret, unencrypted_data),
    do: :crypto.mac(:hmac, :sha256, secret, unencrypted_data)
end

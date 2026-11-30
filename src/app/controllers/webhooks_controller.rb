# POST /webhooks/kit. Kit calls this; nobody else should. It is authenticated by signature only.
# The order of work is fixed by CON-days-since-002 section 1: size, signature and timestamp, JSON parse and
# schema, insert-or-skip, enqueue, respond. No Kit call happens here.
#
# It inherits ActionController::Base, not ApplicationController, so allow_browser (a 406 HTML page for an
# old browser user agent) never runs before the signature check. It is not ActionController::API, so the
# forgery protection module stays and skipping it for one action means something.
class WebhooksController < ActionController::Base
  wrap_parameters false
  skip_forgery_protection only: :create

  # Rails parses a JSON body for its own log line (the Parameters: line) before any code of ours runs.
  # That would parse unsigned bodies and write first_name to the log. Setting the parsed body to an empty hash
  # first means Rails never parses or logs the Kit body. See book/02-rails.md and DIS-days-since-002.
  def process_action(*)
    request.request_parameters = {}
    super
  end

  def create
    # (1) Size. Content-Length is read from the header, so a big body is refused without being read.
    return refuse(413, "too_large") if declared_length > Webhooks::Signature::MAX_BODY_BYTES

    raw = request.raw_post # read once; everything below uses this string
    return refuse(413, "too_large") if raw.bytesize > Webhooks::Signature::MAX_BODY_BYTES

    # (2) Signature and timestamp, over the raw bytes.
    case Webhooks::Signature.verify(header: request.headers["X-Kit-Signature"], raw_body: raw)
    when :stale then return refuse(401, "stale")
    when :bad_signature then return refuse(401, "bad_signature")
    end

    # (3) Parse and check the shape.
    delivery = parse(raw)
    return refuse(400, "malformed") unless delivery && Webhooks::Shapes::DELIVERY.valid?(delivery)

    # (4) to (6) Insert-or-skip, enqueue, answer.
    result = Webhooks::Ingest.call(delivery)
    render json: { received: result.received, duplicates: result.duplicates }
  end

  private

  def declared_length
    request.get_header("CONTENT_LENGTH").to_i
  end

  def parse(raw)
    text = raw.dup.force_encoding(Encoding::UTF_8)
    return nil unless text.valid_encoding?

    JSON.parse(text)
  rescue JSON::ParserError
    nil
  end

  # Logs only the delivery id, cleaned to digits (else "unknown"): a header can hold anything.
  def refuse(status, error)
    id = request.headers["X-Kit-Delivery"].to_s
    id = "unknown" unless id.match?(/\A[0-9]{1,12}\z/)
    logger.info("webhook refused status=#{status} error=#{error} delivery=#{id}")
    render json: { error: error }, status: status
  end
end

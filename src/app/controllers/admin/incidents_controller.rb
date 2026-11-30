require "json_schemer"

module Admin
  # The owner's list of incidents, and the one write the owner makes: a cause and, optionally, the human minutes
  # (CON-days-since-003 section 3, AS section 4). The body is checked against the ADMIN_CLASSIFY schema, not by
  # hand. A JSON body is checked as it comes, so an extra key is refused. A form body is first reduced to the two
  # known fields, an empty minutes field meaning absent and digits becoming an integer.
  class IncidentsController < BaseController
    CLASSIFY = JSONSchemer.schema(Rails.root.join("config/contracts/admin_classify.schema.json"))

    def index
      @incidents = Incident.order(opened_at: :desc, id: :desc)
      @connection = KitConnection.current
    end

    def update
      incident = Incident.find_by(id: params[:id])
      return head(:not_found) unless incident

      body = classify_body
      problems = body.is_a?(Hash) ? failing_paths(body) : [ "" ]
      return render(json: { error: "invalid", paths: problems }, status: :unprocessable_content) if problems.any?

      incident.update!({ cause: body["cause"], classified_at: Time.current }.merge(body.slice("human_minutes")))
      respond_to_update(incident)
    end

    private

    def respond_to_update(incident)
      if request.format.json? || request.content_type.to_s.include?("json")
        render json: { id: incident.id, cause: incident.cause, human_minutes: incident.human_minutes }
      else
        redirect_to admin_path
      end
    end

    def classify_body
      return JSON.parse(request.raw_post) if request.content_type.to_s.include?("json")

      form = params.permit(:cause, :human_minutes).to_h
      minutes = form["human_minutes"].to_s
      form.delete("human_minutes")
      form["human_minutes"] = minutes.match?(/\A[0-9]+\z/) ? minutes.to_i : minutes unless minutes.empty?
      form
    rescue JSON::ParserError
      nil
    end

    # The JSON pointers of what the schema refuses, plus the missing key itself ("/cause").
    def failing_paths(body)
      CLASSIFY.validate(body).flat_map do |error|
        missing = Array(error.dig("details", "missing_keys")).map { |key| "#{error['data_pointer']}/#{key}" }
        [ error["data_pointer"], *missing ]
      end.uniq
    end
  end
end

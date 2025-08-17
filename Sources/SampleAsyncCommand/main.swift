import ArgumentParser
import Foundation

@main
struct FetchCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "fetch",
        abstract: "A sample async command that fetches data from a URL"
    )
    
    @Option(name: .shortAndLong, help: "The URL to fetch data from")
    var url: String = "https://api.github.com/users/octocat"
    
    @Option(name: .shortAndLong, help: "Timeout in seconds")
    var timeout: Double = 10.0
    
    @Flag(name: .shortAndLong, help: "Show verbose output")
    var verbose: Bool = false
    
    func run() async throws {
        if verbose {
            print("Fetching data from: \(url)")
            print("Timeout: \(timeout) seconds")
        }
        
        guard let requestURL = URL(string: url) else {
            throw ValidationError("Invalid URL: \(url)")
        }
        
        var request = URLRequest(url: requestURL)
        request.timeoutInterval = timeout
        
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            
            if let httpResponse = response as? HTTPURLResponse {
                if verbose {
                    print("Status code: \(httpResponse.statusCode)")
                }
                
                guard httpResponse.statusCode == 200 else {
                    throw RuntimeError("HTTP error: \(httpResponse.statusCode)")
                }
            }
            
            if let jsonString = String(data: data, encoding: .utf8) {
                print(jsonString)
            } else {
                throw RuntimeError("Unable to decode response as UTF-8")
            }
            
        } catch {
            if verbose {
                print("Error: \(error)")
            }
            throw error
        }
    }
}

struct RuntimeError: Error, LocalizedError {
    let message: String
    
    init(_ message: String) {
        self.message = message
    }
    
    var errorDescription: String? {
        return message
    }
}
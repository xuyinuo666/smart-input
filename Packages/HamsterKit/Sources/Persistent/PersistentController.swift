//
//  PersistentController.swift
//  HamsterApp
//
//  Created by morse on 16/3/2023.
//

import CoreData
import HamsterPanelsCore

struct PersistentController {
  static let shared = PersistentController()

  let container: NSPersistentContainer
  init() {
    let name = "HamsterApp"

    let storeURL = AppGroupResolver.shared.resolveContainer().containerURL
      .appendingPathComponent("\(name).sqlite")

    let storeDescription = NSPersistentStoreDescription(url: storeURL)
    container = NSPersistentContainer(name: name)
    container.persistentStoreDescriptions = [storeDescription]
    container.loadPersistentStores { _, error in
      if let error = error as NSError? {
        fatalError("Unresolved error \(error), \(error.userInfo)")
      }
    }
  }
}
